# diskhist

Shows where the disk space is going. Once a day it records the size of every
directory on the Data volume, so you can see what is big and what has grown.

## Install

```sh
./install.sh               # build, install and start
./install.sh --uninstall   # remove (snapshots are kept)
```

This puts `diskhist.app` in `~/Applications`, links `diskhist` into
`~/.local/bin` and adds a login agent (`local.diskhist`) that takes the day's
snapshot.

**Then give diskhist.app Full Disk Access** (System Settings → Privacy &
Security). Without it macOS hides Mail, Photos, other apps' data and more, so
sizes come out low and you may get permission prompts. The app is signed ad
hoc, so you have to grant it again after each reinstall.

## Use

Open `diskhist.app`, or run `diskhist`. The window shows free space, the tree
of big directories with what changed, and the selected directory's size over
time. In a terminal:

```sh
diskhist show                      # directories over 10 GB, and what changed
diskhist show --min 2GB --since 7d
diskhist history ~/Library         # one directory, day by day
diskhist list                      # the snapshots
diskhist scan                      # take today's snapshot again now
```

## What is recorded

- Every directory over 1 GB, although only those over 10 GB are shown by
  default, so that a directory's growth is visible before it gets there.
- Space allocated on disk, not file lengths. Hard links are counted once. APFS
  clones are counted each time, so a tree of clones looks bigger than it is.
- Cloud files that aren't downloaded count as nothing, and stay that way.
- Other volumes are not scanned.

Snapshots are JSON files in `~/Library/Application Support/diskhist`, one per
day. They get sparser with age: daily for 30 days, then weekly for a year, then
monthly.
