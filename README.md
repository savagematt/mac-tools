# MacTools

A personal toolkit for macOS: one app, in the menu bar, with a window.

## Install

Double-click **Install.command** (needs Xcode). It builds the app, puts it in
`~/Applications` and opens it. It starts at login from then on.

Then, in the app:

- **Settings → Full Disk Access.** Daily disk scans wait for this, and the Disk
  page and menu say so while they do.
- macOS asks for Bluetooth permission the first time it reconnects headphones.

The first install makes a certificate, "MacTools Local Signing", in your login
keychain and signs the app with it, so that macOS keeps its permissions across
reinstalls. macOS may ask for your login password when it's used. If signing
fails, the app is signed ad hoc, and permissions have to be granted again each
time.

## Headphones

Bluetooth headphones drop into **call mode** (mono, low quality) when anything
uses their mic, or when the headset is just the Mac's sound input, and often
stay there.

The menu bar toolbox gains a phone beside it while the headphones are in call
mode, and "mic" while an app is recording. **Force out of call mode** makes the
built-in mic the default and, if that isn't enough, reconnects the headphones,
unless an app is recording from them. **Keep Bluetooth mics off the default
input** stops it happening; apps with their own mic setting can still choose
the headphone mic.

The page has a log of which app used a mic and when. The ⓘ beside an app shows
its program file, with its dates and who signed it, and its processes, and can
search the web for it. "No mic reported" often means the app was reading the
sound the Mac was playing: macOS counts that as recording too. It also shows a
timeline of the last 24 hours, or time per app by day or month.

## Disk

Once a day the app records the size of every directory over 1 GB on the Data
volume. The page shows free space, the tree of directories with what has
changed, and the selected one's size over time. Right-click a folder to rescan
just that one. Selecting a folder lists its 20 biggest files, as of the last
scan. Right-click a file or folder to stage it for deletion. A bar then shows what
deleting everything staged would gain, with a button that moves it all to the
Trash. The Cleanup tab keeps a log of each of these cleanups.

Right-click a folder and choose "Check when files were last used" to see, for it
and the folders listed inside it, the latest date any file there was changed or
read. macOS only records the first read after a file changes, so a folder may
have been used more recently than this says.

Sizes are space allocated on disk. Hard links are counted once; APFS clones are
counted each time. Cloud files that aren't downloaded count as nothing, and
stay that way. Other volumes are not scanned.

## Controllers

For Xbox controllers that move between machines. **Re-pair** on a named
controller, here or in the menu, does the repeated clicking that System Settings
needs. It forgets any old entry until it's off every list and stays off, asks
you to hold the pair button, and pairs until the controller stays connected for
five seconds. A controller that's already connected is left as it is. **Forget**
does only the forgetting. System Settings often goes on showing a forgotten
controller that's in pairing mode, with a hidden Connect button: Re-pair presses
that instead of forgetting it again. If the old pairing comes back it forgets
that again. It goes on until it works or you press Stop, or after 15 minutes
without it pairing. Then it gives the controller its name back. A log shows each try
and what macOS said. Each run is also saved to a file, with what the Bluetooth
service logged, in `.scratch/logs` of the checkout it was installed from. It
holds the names and addresses of nearby Bluetooth devices, so read it before
sharing it.

macOS lets only its own software forget these controllers, so MacTools presses
the buttons in System Settings for you. It needs **Privacy & Security →
Accessibility** for that, which macOS 27 calls System & App Protection
Override. From macOS 27.3 apps can't pop up a request for it: MacTools shows how
to add it to that list with **+**. It has to be **Override System Protections**,
which covers the whole Mac: with **Choose Apps**, macOS 27.3.1 still hides the
list of devices. Remove it whenever you aren't moving controllers. MacTools
confirms only a question that names the controller.

If the same thing changes nothing three times, it stops believing the list that
says otherwise and tries to connect the controller anyway, or reopens System
Settings and starts afresh.

Pair a new controller in System Settings the first time. From then on MacTools
remembers its name and address, even while it's forgotten. The list is read again
when you come back to MacTools, or press **Refresh**.

## Moonlight

For when Moonlight hangs on launch because macOS's game controller service has
a stuck virtual controller: quits it, restarts the controller services (asking
for your password) and reopens it.

The page and the menu can also turn the AirDrop radio (`awdl0`) off and on. While
it's up it causes dropped frames in a stream over Wi-Fi. AirDrop doesn't work
while it's off, and macOS may turn it back on by itself.

It can also switch the radio off by itself, after it has been on for a while or
as soon as Moonlight is open. That needs a password once, to add
`/etc/sudoers.d/mactools-awdl`, which lets your account run `ifconfig awdl0 up`
and `down` without one. "Remove permission" deletes it. This works while
MacTools is running.

"Check connection" spends about 20 seconds on a stuttering stream: it pings the
router and `1.1.1.1`, measures what Moonlight is receiving, and notes the Wi-Fi
signal, the AirDrop radio and any VPN, then says where the trouble seems to be.
It can't see Moonlight's own count of dropped frames.

## What is kept

Everything stays on this Mac, in `~/Library/Application Support`, and gets
sparser with age. The only traffic MacTools sends out is the pings to `1.1.1.1`,
and only when you press "Check connection". Searching for an app opens Google in
your browser with its name.

| | 30 days | up to a year | after that |
|---|---|---|---|
| Mic history (`btmic/history.json`) | every session | daily totals | monthly totals |
| Disk snapshots (`diskhist/`) | daily | weekly | monthly |

## Development

```sh
swift test
./build.sh       # build/MacTools.app
```

Real controller runs are kept in `Tests/ControllersTests/Logs` and played back by
the tests. `Tests/add-log.py <log> <name>` adds one, without its names and
addresses.

The same program answers `status`, `controllers list|repair|forget <name>` and
`disk show|scan|history|list` in a terminal.
