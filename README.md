# btmic

A tiny macOS menu bar app for Bluetooth headphones that keep dropping into
**call mode**.

When anything uses a Bluetooth headset's microphone, or even when the headset
is just selected as the Mac's sound input, macOS switches the headphones from
high-quality stereo to the mono, low-quality profile used for phone calls.
They often stay that way after the mic is no longer in use. btmic shows when
that has happened, who is listening, and gets you back to stereo.

## What it shows

The menu bar icon is headphones in stereo and a phone in call mode. It reads
"mic" next to the icon while any app is listening to a microphone. Click it
for:

- the headphones' mode: stereo or call mode
- the default input (mic)
- every app listening to a mic, and which mic. An app using the headphone mic
  is flagged, since that is what forces call mode.
- **Force out of call mode**: moves the default input to the built-in mic and,
  if the headphones are still in call mode, reconnects them. If an app is
  holding the headphone mic, it names the app instead.
- **Keep Bluetooth mics off the default input**: turns the guard (below) on
  and off. Shown only when the guard is installed.

The same information is available in a terminal:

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
git tag v1.0.0 && git push origin v1.0.0
```

The [release workflow](.github/workflows/release.yml) builds a universal
(Apple silicon and Intel) app, zips it and publishes a GitHub release.
