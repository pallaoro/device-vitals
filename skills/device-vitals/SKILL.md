---
name: device-vitals
description: Check a Mac's or Linux machine's vitals (free disk and how fast it's falling, swap, memory, the biggest memory users, the kernel's out-of-memory kills) and free disk space safely. Use when the disk is full or filling up, a build or install fails with ENOSPC or "no space left", the machine is slow or swapping, a service died for no clear reason, or the user asks to free up space or check the machine's health.
---

# device-vitals

`vitals.sh` sits next to this file. It is read-only: it measures and lists, and never
deletes anything. Deleting is your step, done deliberately, by the rules below.

## 1. Find the cause before freeing anything

```bash
bash <this skill's folder>/vitals.sh report       # samples 15 s; `report 0` skips the sampling
```

Read the Trend and Suspects lines first:

- **Swap grew while sampling:** memory pressure is eating the disk (macOS keeps swap on the
  same disk). Deleting files only buys minutes. Point the user at the biggest memory users
  the report lists; quitting one is their call.
- **A macOS update is being fetched:** it can take many GB and needs admin rights to see.
  The report says how to pause it.
- **Linux, the kernel killed a process for lack of memory:** that is why the service died.
  Name the process and its memory; adding swap or memory is the fix, not cleaning disk.
- **Losing space with none of these:** something is writing. Look for a build, a download,
  or a log growing, with `find <folder> -xdev -type f -mmin -10 -size +100M`.

If free space is under about 100 MB, your own shell may fail to start (agent tools write
their output to a temp folder on the same disk). Ask the user to free the first few hundred
MB by hand, from the list in step 2.

## 2. List what can go

```bash
bash <this skill's folder>/vitals.sh space        # 30 s to a minute on a busy Mac
```

Each row has a KIND. Act on it exactly:

| KIND | Meaning | What you do |
|---|---|---|
| safe | A cache its tool recreates on demand | Delete it when the user asked to free space |
| tool | Pruned with its own command | Run that command (ask first if it needs sudo) |
| ask | The owner decides: Downloads, Trash, browser cache, another session's temp folder, Docker images, simulators | Show the user the size and the exact command; don't run it |
| never | Holds data or is in use: Docker volumes, a temp folder a process is working in | Leave it alone and don't offer it |

Biggest first. Delete by absolute path, one item at a time, and run
`df -h /System/Volumes/Data` (macOS) or `df -h / $HOME` (Linux) after each step. Report what
`df` says came back, never the size the list showed.

## What the sizes don't tell you

These were each measured with `df` after the fact:

- **`du` overcounts on copy-on-write disks.** APFS clones and shared blocks are counted once
  per file. A pnpm store that `du` prices at 3 GB can give back 0.4 GB, and a package
  manager's "freed 2.9 GB" can be mostly clones still held by projects.
- **pnpm keeps one store folder per major version**, and each pnpm major prunes only its own.
- **Docker Desktop on macOS** frees space inside its VM first. The Mac gets it back later,
  sometimes only after quitting Docker. `docker info` can hang when Docker is half started.
- **Deleting an iOS simulator runtime with `xcrun simctl runtime delete` can free nothing.**
  The runtime leaves the list but its asset stays under
  `/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/`. Removing it takes admin
  rights or Xcode > Settings > Components. Erasing simulators frees little: their data is
  clones of the runtime.
- **A coding agent's temp folder** (`/private/tmp/claude-<uid>/...`) can hold gigabytes of
  downloads. It is only safe to delete once its session has ended. A session works in its
  project folder, not its temp folder, so the list matches the temp folder's name (the
  project path with `/` and `.` turned into `-`) against running processes. A folder whose
  project has no running process and no writes for an hour is `ask`, never `safe`.
- **An app's memory is the sum of its helpers.** A browser with 40 tabs shows as dozens of
  processes; the report adds them up per app.

## Linux specifics

- `sudo` steps (`apt-get clean`, `journalctl --vacuum-size=200M`, rotated logs in `/var/log`)
  are the user's to approve.
- A separate `/home` is reported on its own line: it is often the one that fills up.
- With no swap configured, the kernel kills the biggest process when memory runs out. The
  report shows the last kills from the kernel log.
