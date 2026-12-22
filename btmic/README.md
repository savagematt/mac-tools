# btmic

A tiny macOS menu bar app for Bluetooth headphones that keep dropping into
**call mode**.

When anything uses a Bluetooth headset's microphone, or even when the headset
is just selected as the Mac's sound input, macOS switches the headphones from
high-quality stereo to the mono, low-quality profile used for phone calls.
They often stay that way after the mic is no longer in use. btmic shows when
that has happened, who is listening, and gets you back to stereo.

## Usage

The icon is headphones in stereo and a phone in call mode, with "mic" next to
it while an app is recording.

The menu lists the headphones' mode, the default input, and the apps
recording and from which mic. An app recording from the headphone mic is
marked ⚠︎.

**Mic history…** opens a window showing which apps used a mic and when the
headphones were in call mode: a timeline of the last 24 hours, or time per app
by day or month. It is recorded only while btmic is running, and stays on this
Mac, in `~/Library/Application Support/btmic/history.json`. It gets sparser with
age: every session for 30 days, then daily totals for a year, then monthly
totals. `./test.sh` tests that.

**Force out of call mode** sets the default input to the built-in mic. If the
headphones stay in call mode, it reconnects them, unless an app is recording
from the headphone mic, in which case it tells you which app.

**Keep Bluetooth mics off the default input** turns the guard (see below) on
or off. It only appears when the guard is installed.

For the same information in a terminal:

```sh
~/Applications/btmic.app/Contents/MacOS/btmic --status
```

## Install

Requires macOS 14.2 or later.

**From a release:** download the zip from
[Releases](../../releases), unzip it and move `btmic.app` to `Applications`.
The app is not notarized, so macOS will block the first launch; allow it once
with:

```sh
xattr -dr com.apple.quarantine /Applications/btmic.app
```

**From source:** with Xcode or the Command Line Tools installed,

```sh
./build.sh
```

builds the app and installs it in `~/Applications`.

To start btmic at login, add it in System Settings → General → Login Items.

If the icon doesn't appear, the menu bar is probably full: icons that don't
fit beside a MacBook's notch are hidden. Hold ⌘ and drag other icons out of
the menu bar to make room.

The first time btmic reconnects the headphones, macOS asks for Bluetooth
permission.

## The guard (optional)

macOS tends to make the headset mic the default input again every time the
headphones connect, which puts them straight back into call mode. The guard is
a small background helper that switches the default input back to the
built-in mic whenever a Bluetooth mic becomes the default.

```sh
guard/install.sh               # install and start it; it runs at login
guard/install.sh --uninstall   # remove it
```

It logs each switch to `~/Library/Logs/btmic-guard.log`. While it runs you
can't keep a Bluetooth mic as the default input: turn it off from btmic's menu
when you want to use the headphone mic. Apps with their own mic setting
(Zoom, Discord, …) can still choose the headphone mic directly.

## Releasing

Push a version tag:

```sh
git tag btmic-v1.0.0 && git push origin btmic-v1.0.0
```

The [release workflow](../.github/workflows/btmic-release.yml) builds a universal
(Apple silicon and Intel) app, zips it and publishes a GitHub release.
