#!/bin/bash
# device-vitals: why is this machine running out of disk or memory, and what can go.
# Read-only. It measures and lists; it never deletes anything.
#
#   vitals.sh            report: disk, its trend, swap, memory, likely cause
#   vitals.sh space      what could be cleared, biggest first, with how
#   vitals.sh report 30  sample the trend over 30 seconds (default 15, 0 skips it)
#
# macOS and Linux. Uses only what the system ships with (df, du, ps, find, perl).

set -u
export LC_ALL=C

OS=$(uname -s)
case "$OS" in
Darwin) VOL=/System/Volumes/Data; [ -d "$VOL" ] || VOL=/ ;;
Linux) VOL=/ ;;
*) echo "device-vitals supports macOS and Linux, not $OS" >&2; exit 2 ;;
esac
# On Linux, a separate /home is usually the one that fills up.
HOMEVOL=$(df -k "$HOME" | awk 'NR==2 {print $6}')
[ "$OS" = Darwin ] && HOMEVOL=$VOL

# ---------- helpers ----------

free_kb() { df -k "$1" | awk 'NR==2 {print $4}'; }
total_kb() { df -k "$1" | awk 'NR==2 {print $2}'; }
gb() { awk -v k="$1" 'BEGIN {printf "%.2f GB", k/1048576}'; }
human() {
	awk -v k="$1" 'BEGIN {
		if (k >= 1048576) printf "%.1f GB", k/1048576;
		else if (k >= 1024) printf "%d MB", k/1024;
		else printf "%d KB", k }'
}
size_kb() { du -sk "$1" 2>/dev/null | awk '{s=$1} END {print s+0}'; }
mtime() { if [ "$OS" = Darwin ]; then stat -f %m "$1"; else stat -c %Y "$1"; fi; }
age_min() { echo $(( ( $(date +%s) - $(mtime "$1") ) / 60 )); }
# Newest file modification time under a folder, in epoch seconds.
newest() {
	if [ "$OS" = Darwin ]; then find "$1" -type f -exec stat -f %m {} + 2>/dev/null | sort -n | tail -1
	else find "$1" -type f -printf '%T@\n' 2>/dev/null | sort -n | tail -1 | cut -d. -f1; fi
}

# Run a command, giving up after N seconds. macOS has no timeout(1), and Go programs such
# as docker ignore SIGALRM, so a watchdog sends TERM, then KILL. A half-started Docker
# Desktop makes `docker info` hang forever.
limit() {
	if ! command -v perl >/dev/null 2>&1; then shift; "$@"; return; fi
	perl -e '$n = shift; $p = fork; if (!$p) { exec @ARGV; exit 127 }
		$SIG{ALRM} = sub { kill "TERM", $p; sleep 1; kill "KILL", $p; exit 124 };
		alarm $n; waitpid($p, 0); exit($? >> 8)' "$@"
}

swap_mb() { # used swap, in MB
	if [ "$OS" = Darwin ]; then
		sysctl -n vm.swapusage | awk '{for (i=1;i<=NF;i++) if ($i=="used") {v=$(i+2); sub("M","",v); print int(v)}}'
	else
		awk '/^SwapTotal/ {t=$2} /^SwapFree/ {f=$2} END {print int((t-f)/1024)}' /proc/meminfo
	fi
}
swap_line() {
	if [ "$OS" = Darwin ]; then sysctl -n vm.swapusage | awk '{print $6 " used of " $3}'
	else awk '/^SwapTotal/ {t=$2} /^SwapFree/ {f=$2} END {if (t==0) print "none configured"; else printf "%dM used of %dM\n", (t-f)/1024, t/1024}' /proc/meminfo; fi
}
memory_line() {
	if [ "$OS" = Darwin ]; then memory_pressure 2>/dev/null | awk -F': ' '/free percentage/ {print $2 " free"}'
	else awk '/^MemTotal/ {t=$2} /^MemAvailable/ {a=$2} END {printf "%d%% available (%d of %d MB)\n", a*100/t, a/1024, t/1024}' /proc/meminfo; fi
}

# Every process's working directory, one per line, to tell whether a folder is in use.
cwds() {
	if [ "$OS" = Darwin ]; then lsof -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'
	else for p in /proc/[0-9]*; do readlink "$p/cwd" 2>/dev/null; done; fi
}

# The journal's size in MB, from "Archived and active journals take up 183.1M ...".
journal_mb() {
	journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGT]' | head -1 |
		awk '{n=$0+0; u=substr($0,length($0)); m=(u=="K")?n/1024:(u=="G")?n*1024:(u=="T")?n*1048576:n; print int(m)}'
}

docker_up() { command -v docker >/dev/null 2>&1 && limit 5 docker info >/dev/null 2>&1; }

# ---------- report ----------

report() {
	local secs=${1:-15}
	local free swap
	free=$(free_kb "$VOL")
	swap=$(swap_mb)
	echo "Disk    $(gb "$free") free of $(gb "$(total_kb "$VOL")") ($VOL)"
	if [ "$HOMEVOL" != "$VOL" ]; then
		echo "        $(gb "$(free_kb "$HOME")") free of $(gb "$(total_kb "$HOME")") ($HOMEVOL, where your home folder is)"
	fi

	local disk_rate=0 swap_delta=0
	if [ "$secs" -gt 0 ]; then
		sleep "$secs"
		local free2 swap2
		free2=$(free_kb "$VOL")
		swap2=$(swap_mb)
		disk_rate=$(( (free - free2) * 60 / secs / 1024 )) # MB used per minute
		swap_delta=$(( swap2 - swap ))
		free=$free2
		if [ "$disk_rate" -gt 0 ]; then echo "Trend   losing ${disk_rate} MB a minute (measured over ${secs}s)"
		else echo "Trend   steady (measured over ${secs}s)"; fi
	fi

	local grew=""
	[ "$swap_delta" -ne 0 ] && grew=", ${swap_delta} MB more than ${secs}s ago"
	echo "Swap    $(swap_line)$grew"
	echo "Memory  $(memory_line)"
	echo
	echo "Biggest memory users (helpers counted with their app)"
	ps -axo rss=,comm= 2>/dev/null | awk '
		{ rss=$1; $1=""; path=substr($0,2)
		  if (match(path, /\/[^\/]*\.app\//)) name=substr(path, RSTART+1, RLENGTH-2)
		  else { n=split(path, p, "/"); name=p[n] }
		  sum[name]+=rss }
		END { for (n in sum) printf "%d\t%s\n", sum[n], n }' |
		sort -rn | head -8 | awk -F'\t' '{printf "  %6d MB  %s\n", $1/1024, $2}'

	echo
	echo "Suspects"
	local found=0
	if [ "$swap_delta" -gt 50 ]; then
		echo "  - Swap grew ${swap_delta} MB while sampling. Memory pressure is taking the space"
		[ "$OS" = Darwin ] && echo "    (macOS keeps swap on this same disk)."
		echo "    Quit the biggest memory users above; deleting files won't stop it."
		found=1
	fi
	if [ "$OS" = Darwin ]; then
		local upd=/System/Library/AssetsV2/com_apple_MobileAsset_MacSoftwareUpdate
		if [ -d "$upd" ] && [ "$(age_min "$upd")" -lt 1440 ]; then
			echo "  - A macOS update was being fetched in the last 24 h. Its size needs admin rights to read."
			echo "    To pause: System Settings > General > Software Update > (i) next to Automatic Updates."
			found=1
		fi
		if tmutil listlocalsnapshots / 2>/dev/null | grep -q 'update'; then
			echo "  - macOS holds an update snapshot (tmutil listlocalsnapshots /). It goes once the update installs."
			found=1
		fi
		local raw="$HOME/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"
		if [ -f "$raw" ]; then
			echo "  - Docker's disk image takes $(human "$(size_kb "$raw")"). The space listing shows what Docker can give back."
			found=1
		fi
	else
		# The kernel's out-of-memory killer: the usual reason a service "just died".
		local kills
		kills=$( { journalctl -k --since "-24h" --no-pager -q 2>/dev/null || dmesg 2>/dev/null; } |
			grep -iE 'killed process|out of memory' | tail -3)
		if [ -n "$kills" ]; then
			echo "  - The kernel killed processes for lack of memory (last 24 h, newest last):"
			printf "%s\n" "$kills" | sed -E 's/^/      /' | cut -c1-160
			found=1
		fi
		local jd
		jd=$(journal_mb)
		if [ "${jd:-0}" -gt 500 ]; then
			echo "  - The system journal takes ${jd} MB. To cap it: sudo journalctl --vacuum-size=200M"
			found=1
		fi
		if docker_up; then
			echo "  - Docker: $(limit 10 docker system df --format '{{.Type}} {{.Size}} ({{.Reclaimable}} reclaimable)' 2>/dev/null | paste -sd ';' - | sed 's/;/; /g')"
			found=1
		fi
	fi
	[ "$found" -eq 0 ] && echo "  - none of the usual ones"

	echo
	if [ "$free" -lt 524288 ]; then
		echo "Verdict: critical, under 0.5 GB free. Near zero, shells and agent tools stop starting. Free space now."
	elif [ "$disk_rate" -gt 20 ]; then
		echo "Verdict: draining. At this rate the disk is full in about $(( free / 1024 / disk_rate )) min."
	elif [ "$free" -lt 3145728 ]; then
		echo "Verdict: low, under 3 GB free. Builds and installs may fail."
	else
		echo "Verdict: fine."
	fi
}

# ---------- space ----------

# One row: size_kb, kind, what, how to clear it. Rows under 10 MB are left out.
row() { [ "${1:-0}" -gt 10240 ] && printf "%s\t%s\t%s\t%s\n" "$1" "$2" "$3" "$4"; return 0; }
note() { printf "0\t%s\t%s\t%s\n" "$1" "$2" "$3"; }
candidate() { [ -e "$2" ] && row "$(size_kb "$2")" "$1" "$2" "$3"; return 0; }

space_rows() {
	local c="$HOME/.cache"
	# Caches the tools that made them recreate on demand.
	for p in "$HOME/.npm/_cacache" "$c/pip" "$c/uv" "$c/pypoetry" "$c/node-gyp" "$c/ms-playwright" \
		"$c/puppeteer" "$c/electron" "$c/go-build" "$HOME/.cargo/registry/cache" "$HOME/.gradle/caches"; do
		candidate safe "$p" "delete the folder"
	done
	candidate tool "$HOME/.bun/install/cache" "bun pm cache rm"

	if [ "$OS" = Darwin ]; then
		local L="$HOME/Library/Caches"
		for p in "$L/pnpm" "$L/Yarn" "$L/pip" "$L/pypoetry" "$L/node-gyp" "$L/Homebrew" "$L/electron" \
			"$L/electron-builder" "$L/ms-playwright" "$L/CocoaPods" "$L/go-build" \
			"$HOME/Library/Developer/Xcode/DerivedData"; do
			candidate safe "$p" "delete the folder"
		done
		candidate safe "$L/com.spotify.client" "quit Spotify, then delete the folder's contents"
		candidate tool "$HOME/Library/pnpm/store" "pnpm store prune (each pnpm major prunes only its own store folder)"
		local old
		old=$(find "$HOME/Library/Logs" -type f -mtime +7 -exec stat -f %z {} + 2>/dev/null | awk '{s+=$1} END {print int(s/1024)}')
		row "${old:-0}" safe "$HOME/Library/Logs (files older than 7 days)" "find ~/Library/Logs -type f -mtime +7 -delete"
		candidate ask "$HOME/.Trash" "empty the Trash"
		candidate ask "$L/Google/Chrome" "Chrome > Settings > Delete browsing data > Cached images and files"
		candidate ask "$HOME/Library/Developer/CoreSimulator/Devices" "xcrun simctl delete unavailable; erase or delete simulators you don't use"
	else
		for p in "$c/pnpm" "$c/yarn" "$c/Homebrew"; do candidate safe "$p" "delete the folder"; done
		candidate tool "$HOME/.local/share/pnpm/store" "pnpm store prune"
		candidate tool /var/cache/apt/archives "sudo apt-get clean"
		local jd
		jd=$(journal_mb)
		[ "${jd:-0}" -gt 250 ] && row $(( jd * 1024 )) tool "system journal" "sudo journalctl --vacuum-size=200M"
		local gz
		gz=$(find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' \) -printf '%s\n' 2>/dev/null | awk '{s+=$1} END {print int(s/1024)}')
		row "${gz:-0}" tool "/var/log (rotated logs)" "sudo find /var/log -type f \\( -name '*.gz' -o -name '*.[0-9]' \\) -delete"
		candidate ask "$HOME/.local/share/Trash" "empty the Trash"
	fi
	candidate ask "$HOME/Downloads" "look through it"

	if docker_up; then
		local bc
		bc=$(limit 10 docker system df --format '{{.Type}}\t{{.Size}}' 2>/dev/null | awk -F'\t' '/Build Cache/ {print $2}')
		[ -n "$bc" ] && [ "$bc" != "0B" ] && note tool "docker build cache ($bc)" "docker builder prune -af (on macOS the space comes back once Docker releases it, sometimes only after quitting Docker)"
		note ask "docker images" "docker images, then docker rmi the ones you don't need"
		note never "docker volumes" "they hold data (databases): remove one only by name, on purpose"
	elif command -v docker >/dev/null 2>&1 && pgrep -f 'com.docker.backend|dockerd' >/dev/null; then
		note ask "docker (running but not answering within 5s)" "restart Docker, then run this again to see its build cache and images"
	fi

	# Coding agents' temp folders: an idle one belongs to a session that ended.
	local uid root=""
	uid=$(id -u)
	for r in "/private/tmp/claude-$uid" "/tmp/claude-$uid"; do [ -d "$r" ] && { root=$r; break; }; done
	if [ -n "$root" ]; then
		local in_use d kb last idle users
		in_use=$(cwds)
		local projects
		projects=$(printf "%s\n" "$in_use" | sed 's/[\/.]/-/g' | sort -u)
		for d in "$root"/*/; do
			[ -d "$d" ] || continue
			d=${d%/}
			kb=$(size_kb "$d")
			[ "$kb" -gt 102400 ] || continue
			last=$(newest "$d")
			idle=$(( ( $(date +%s) - ${last:-0} ) / 60 ))
			# A session works in its project, not in its temp folder. The folder is named after
			# the project's path with / and . turned into -, so match it against every
			# process's working directory encoded the same way.
			users=$(printf "%s\n" "$projects" | grep -cxF -e "${d##*/}")
			users=$(( users + $(printf "%s\n" "$in_use" | grep -cF "$d/") ))
			if [ "$users" -eq 0 ] && [ "$idle" -gt 60 ]; then
				row "$kb" ask "$d" "Claude Code session temp, idle ${idle} min, no running process in its project: delete if that session is done"
			else
				row "$kb" never "$d" "Claude Code session temp, its session is still running in its project (last write ${idle} min ago)"
			fi
		done
	fi
}

space() {
	echo "Sizing candidates (this can take a minute)..." >&2
	space_rows | sort -t"$(printf '\t')" -k1,1rn | awk -F'\t' '
		BEGIN { printf "%-9s %-6s %s\n", "SIZE", "KIND", "WHAT  (how)" }
		{ s = $1 >= 1048576 ? sprintf("%.1f GB", $1/1048576) : ($1 >= 1024 ? sprintf("%d MB", $1/1024) : "-")
		  printf "%-9s %-6s %s\n          (%s)\n", s, $2, $3, $4 }'
	cat <<'EOF'

KIND  safe: recreated on demand. tool: prune with its own command. ask: the owner decides.
      never: holds data or is in use. du overcounts on copy-on-write disks (APFS clones,
      shared blocks), so measure what came back with df after each step, not with these sizes.
EOF
}

case "${1:-report}" in
report) report "${2:-15}" ;;
space) space ;;
-h | --help | help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//' ;;
*) echo "usage: vitals.sh [report [seconds] | space]" >&2; exit 2 ;;
esac
