# device-vitals

Why is this machine running out of disk or memory, and what can safely go?

One read-only shell script for macOS and Linux, an agent skill that tells a coding agent
(Claude Code, Codex, Cursor, OpenCode, Antigravity, or anything that reads `SKILL.md`) how to act on it
without deleting the wrong thing, and a one-click Claude Desktop extension.

A real run on a Mac that keeps filling up:

```
$ vitals.sh
Disk    2.88 GB free of 460.43 GB (/System/Volumes/Data)
Trend   losing 7 MB a minute (measured over 15s)
Swap    4043.50M used of 5120.00M
Memory  65% free

Biggest memory users (helpers counted with their app)
   10989 MB  Google Chrome.app
    4968 MB  claude
    4499 MB  Ateam.app
    1146 MB  next-server (v15.5.23)
    1036 MB  Spotify.app
     969 MB  codex
     729 MB  node
     559 MB  Granola.app

Suspects
  - A macOS update was being fetched in the last 24 h. Its size needs admin rights to read.
    To pause: System Settings > General > Software Update > (i) next to Automatic Updates.
  - macOS holds an update snapshot (tmutil listlocalsnapshots /). It goes once the update installs.
  - Docker's disk image takes 6.3 GB. See `vitals.sh space`.

Verdict: low, under 3 GB free. Builds and installs may fail.
```

## Why

A full disk rarely has one cause. Caches grow, but so does swap, an OS update downloads in
the background, Docker's disk image keeps space it already freed, and on a server the kernel
quietly kills the biggest process when memory runs out. `du` makes it worse by promising
space that copy-on-write disks never give back.

`device-vitals` samples free space and swap over a few seconds, so it can tell "something is
writing" from "memory pressure is eating the disk", and it sorts what could be deleted by
how safe that is.

## Use

```bash
vitals.sh              # report: disk, its trend, swap, memory, likely cause
vitals.sh report 30    # sample over 30 seconds instead of 15 (0 skips sampling)
vitals.sh space        # what could be cleared, biggest first, and how
```

Run it without installing anything:

```bash
curl -fsSL https://raw.githubusercontent.com/pallaoro/device-vitals/main/skills/device-vitals/vitals.sh | bash -s report
```

Or on a server over SSH, from your own copy:

```bash
ssh my-server 'bash -s space' < skills/device-vitals/vitals.sh
```

`space` marks each item:

| KIND | Meaning |
|---|---|
| safe | A cache its tool recreates on demand |
| tool | Prune it with its own command (`pnpm store prune`, `apt-get clean`, ...) |
| ask | Yours to decide: Downloads, Trash, browser cache, Docker images, the temp folder of an agent session that has ended |
| never | Holds data or is in use: Docker volumes, the temp folder of an agent session still running |

The script never deletes anything.

## Install the skill

```bash
git clone https://github.com/pallaoro/device-vitals
cp -R device-vitals/skills/device-vitals ~/.claude/skills/    # Claude Code
cp -R device-vitals/skills/device-vitals ~/.agents/skills/    # Codex, Cursor, OpenCode
cp -R device-vitals/skills/device-vitals ~/.gemini/skills/    # Antigravity
```

Then ask your agent "why is my disk full?" or "free up some space".

## Claude Desktop (MCP)

Download `device-vitals.mcpb` from the [latest release](https://github.com/pallaoro/device-vitals/releases/latest)
and double-click it: Claude Desktop installs it, using the Node it ships with. Then ask Claude
"why is my disk filling up?". macOS only.

It adds two read-only tools, `vitals_report` and `vitals_space`, which run the same script.
There is no delete tool on purpose: Claude shows you what could go and the command for it,
and deleting stays your step.

When it measures a folder macOS protects, such as Downloads, macOS may ask whether Claude
may access it. If you say no, that folder is left out of the list, or shows only the part
macOS let it read.

Other MCP clients, from a clone:

```bash
cd mcp && npm ci && cp ../skills/device-vitals/vitals.sh server/
# then point your client at: node /path/to/device-vitals/mcp/server/index.js
```

## What it checks

| | macOS | Linux |
|---|---|---|
| Free disk and its trend | data volume | `/` and a separate `/home` |
| Swap and memory | `vm.swapusage`, `memory_pressure` | `/proc/meminfo` |
| Memory by app | helpers summed per `.app` | per process name |
| Suspects | swap growth, macOS update download and snapshot, Docker's disk image | swap growth, out-of-memory kills in the kernel log, journal size, Docker |
| Space | package manager caches, Xcode DerivedData, old logs, Spotify, Chrome, simulators, Docker, agent temp folders | package manager caches, apt, journal, rotated logs, Docker, agent temp folders |

It needs only what the system ships with: `bash`, `df`, `du`, `ps`, `find` and `perl`.

## License

MIT
