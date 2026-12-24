<p align="center">
  <a href="https://github.com/makolay322/kolay-mac/releases/download/display-latest/KolayDisplay.zip"><img src="https://img.shields.io/badge/%E2%AC%87_Display-0969da?style=for-the-badge" alt="⬇ Display"></a>
  <a href="https://github.com/makolay322/kolay-mac/releases/download/mouse-latest/KolayMouse.zip"><img src="https://img.shields.io/badge/%E2%AC%87_Mouse-0969da?style=for-the-badge" alt="⬇ Mouse"></a>
  <a href="https://github.com/makolay322/kolay-mac/releases/download/snap-latest/KolaySnap.zip"><img src="https://img.shields.io/badge/%E2%AC%87_Snap-0969da?style=for-the-badge" alt="⬇ Snap"></a>
  <a href="https://github.com/makolay322/kolay-mac/releases/download/eq-latest/KolayEQ.zip"><img src="https://img.shields.io/badge/%E2%AC%87_EQ-0969da?style=for-the-badge" alt="⬇ EQ"></a>
</p>

# Kolay Mac

Small menu bar apps for macOS, no dependencies, no telemetry. (*Kolay* is Turkish for "easy".) UI in English and Turkish.

| | App | What it does |
|---|---|---|
| <img src="Resources/icons/display.png" width="40" alt=""> | **Kolay Display** | Resolution, HiDPI and refresh rate; monitor brightness and volume over DDC with adjustable response curves; media keys; software volume for HDMI/DisplayPort outputs that have no volume control |
| <img src="Resources/icons/mouse.png" width="40" alt=""> | **Kolay Mouse** | One profile per mouse: scrolling, pointer, side grid and buttons, with every advanced option behind it |
| <img src="Resources/icons/snap.png" width="40" alt=""> | **Kolay Snap** | Snap the window left, right or fill the screen (⌃⌥ ← → ↑ by default, ↩ also fills the screen) |
| <img src="Resources/icons/eq.png" width="40" alt=""> | **Kolay EQ** | Parametric equaliser for one output device, via Core Audio process taps |

Requires Apple Silicon and macOS 14.4 or later.

## Install (any Mac, no developer tools)

```sh
curl -fsSL https://raw.githubusercontent.com/makolay322/kolay-mac/main/install.sh | sh
```

Only some of them: append `-s -- display snap`. Apps go to `~/Applications`.

Then allow, when asked, under **System Settings → Privacy & Security**:

| App | Permission |
|---|---|
| Kolay Snap, Kolay Mouse | Accessibility (Mouse may also ask for Input Monitoring) |
| Kolay Display | Accessibility (media keys); audio recording (only for software volume) |
| Kolay EQ | Screen & System Audio Recording |

## Updates

Each app checks this repository's releases after launch and every six hours, and on demand from its panel. An update is installed only if it is signed with the same certificate as the running app, so permissions survive updates.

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

Starting over with a different key (`signing.sh create`) means updating the certificate hash in `install.sh` and reinstalling the apps once, because installed apps reject updates signed by another certificate.

## Credits and license

[MIT](LICENSE). Kolay Mouse ports parts of [LinearMouse](https://github.com/linearmouse/linearmouse) (see `Sources/KolayMouse/NOTICE.md`). The EQ audio path follows [MacEQ](https://github.com/jatinindia/MacEQ); filter maths follows the RBJ Audio EQ Cookbook. Sample EQ profiles target RTINGS measurements; not affiliated with RTINGS.
