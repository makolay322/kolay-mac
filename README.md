# Kolay Mac

One small menu bar app for macOS, no dependencies, no telemetry. (*Kolay* is Turkish for "easy".) UI in English and Turkish. Each tool can be switched off on the settings page.

| | Tool | What it does |
|---|---|---|
| <img src="Resources/icons/display.png" width="40" alt=""> | **Display** | Resolution, HiDPI and refresh rate; monitor brightness and volume over DDC with adjustable response curves; media keys; software volume for HDMI/DisplayPort outputs that have no volume control |
| <img src="Resources/icons/mouse.png" width="40" alt=""> | **Mouse** | One profile per mouse: scrolling, pointer, side grid and buttons, with every advanced option behind it |
| <img src="Resources/icons/snap.png" width="40" alt=""> | **Window** | Snap the window left, right or fill the screen (⌃⌥ ← → ↑ by default, ↩ also fills the screen) |
| <img src="Resources/icons/eq.png" width="40" alt=""> | **Sound** | Parametric equaliser for one output device, via Core Audio process taps |

Requires Apple Silicon and macOS 14.4 or later.

## Install (any Mac, no developer tools)

```sh
curl -fsSL https://raw.githubusercontent.com/makolay322/kolay-mac/main/install.sh | sh
```

The app goes to `~/Applications` and replaces the separate Kolay Display, Mouse, Snap and EQ apps of version 1.x, keeping their settings.

Then allow, when asked, under **System Settings → Privacy & Security**: Accessibility (windows, mouse, media keys; Mouse may also ask for Input Monitoring) and Screen & System Audio Recording (equaliser and software volume).

## Updates

The app checks this repository's releases after launch and every six hours, and on demand from its panel. An update is installed only if it is signed with the same certificate as the running app, so permissions survive updates.

## Moving settings to a new Mac

```sh
sh scripts/settings.sh export ~/Desktop/kolay-settings.tar.gz   # old Mac
sh scripts/settings.sh import ~/Desktop/kolay-settings.tar.gz   # new Mac
```

## Building and releasing

Command Line Tools are enough (`xcode-select --install`). The signing key is **not** in the repository.

```sh
sh scripts/signing.sh export ~/Desktop/kolay-signing.p12   # on the Mac that has the key
sh scripts/signing.sh import ~/Desktop/kolay-signing.p12   # on the new Mac
sh scripts/build.sh && sh scripts/install-local.sh
sh scripts/release.sh 1.0.1              # after committing and pushing
```

Starting over with a different key (`signing.sh create`) means updating the certificate hash in `install.sh` and reinstalling the app once, because an installed app rejects updates signed by another certificate.

## Credits and license

[MIT](LICENSE). Kolay Mouse ports parts of [LinearMouse](https://github.com/linearmouse/linearmouse) (see `Sources/KolayMouse/NOTICE.md`). The EQ audio path follows [MacEQ](https://github.com/jatinindia/MacEQ); filter maths follows the RBJ Audio EQ Cookbook. Sample EQ profiles target RTINGS measurements; not affiliated with RTINGS.
