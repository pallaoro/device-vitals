# device-vitals

Why is this machine running out of disk or memory, and what can safely go?

One read-only shell script for macOS and Linux, plus an agent skill that tells a coding
agent (Claude Code, Codex, Cursor, OpenCode, or anything that reads `SKILL.md`) how to act
on it without deleting the wrong thing.

A Mac that was filling up (app names shortened):

```
$ vitals.sh
Disk    0.54 GB free of 460.43 GB (/System/Volumes/Data)
Trend   losing 92 MB a minute (measured over 15s)
Swap    5120.00M used of 5120.00M, 1003 MB more than 15s ago
Memory  54% free

Biggest memory users (helpers counted with their app)
   10420 MB  Google Chrome.app
    4291 MB  Electron.app
    1213 MB  Spotify.app
     ...

Suspects
  - Swap grew 1003 MB while sampling. Memory pressure is taking the space
    (macOS keeps swap on this same disk).
    Quit the biggest memory users above; deleting files won't stop it.
  - A macOS update was being fetched in the last 24 h. Its size needs admin rights to read.

Verdict: critical, under 0.5 GB free. Near zero, shells and agent tools stop starting. Free space now.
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
| ask | Yours to decide: Downloads, Trash, browser cache, Docker images, an agent session's temp folder |
| never | Holds data or is in use: Docker volumes, a folder a process is working in |

The script never deletes anything.

## Install the skill

```bash
git clone https://github.com/pallaoro/device-vitals
cp -R device-vitals/skills/device-vitals ~/.claude/skills/    # Claude Code
cp -R device-vitals/skills/device-vitals ~/.agents/skills/    # Codex, Cursor, OpenCode
```

Then ask your agent "why is my disk full?" or "free up some space".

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
