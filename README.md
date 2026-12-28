<p align="center">
  <img src="assets/banner.png" alt="stray on iOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/ju4nm8/stray-on-ios/releases/latest"><strong>Download v1.0.2</strong></a>
  &nbsp;·&nbsp;
  <a href="README.es.md">Español</a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md">Changelog</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/ju4nm8/stray-ios-research">Research &amp; Logs</a>
</p>

A compatibility shim layer and a small Mac patcher app that let you run the macOS ARM64 version of *Stray* on an iPhone. You need to own *Stray* on macOS — nothing from the game is included here.

Tested on an iPhone 17 Pro Max (A19 Pro, iOS 27.4). It hits **56–64 FPS** at **1912×880** fullscreen using Apple's **Metal4FX** upscaler (1282×590 internal) and optional **MetalFX Frame Gen 2X**. Audio, saves, fur (`GFur` capped at 8 shells), foliage, lighting, water, and in-game graphics settings all work, and the touch HUD ships with 4 themes (auto-hiding when you connect a controller).

## Installing

You need a Mac with Xcode (iOS SDK), an Apple Development certificate, and an iPhone on iOS 17+ (A19 Pro recommended for Metal4FX and Frame Gen). A profile with `increased-memory-limit` helps avoid memory kills in bigger chapters — see [`configs/entitlements.template.plist`](configs/entitlements.template.plist).

1. **Convert `Stray.app` to an iOS bundle** using [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public):
   ```bash
   git clone https://github.com/zorrobyte/macos-on-ios-public.git
   python3 macos-on-ios-public/scripts/convert_app.py "/path/to/Stray.app" ./Stray-iOS.app com.example.strayios
   ```
2. **Grab [`Stray-on-iOS-Patcher-v1.0.2.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)** and open **`StrayIOSPatcher.app`** (it's self-contained, so you can drop it anywhere on your Mac).
3. **Drag in `Stray-iOS.app`**, pick your certificate, optional entitlements file, and your connected iPhone, then hit **Patch, Sign & Install**.
   *(If you prefer the command line, run `scripts/install_stray_ios.sh --help`.)*

On the phone, tap the gear icon (`⚙`) in the top-right corner to switch HUD themes, sensitivity, button labels, Metal HUD, or toggle Frame Gen (`OFF` / `2X`).

## Known Bugs

- **Pipe fall cutscene into the sewers (untested):** At the end of the outside-world section, when the cat walks across the pipe, the screen distorts and drops into the sewers (`Bink_InsideTheWall_Falling_ZONE.bk2`) before the next cutscene gives control back. That transition can show a black box or glitch/skip. The fix note is documented here, **but it hasn't been tested or verified on device yet**.
- **Frame Gen 2X on iOS 27.4 beta:** Works on `test93`, though MetalFX Frame Interpolator can still throw occasional GPU faults during scene loads on some beta builds. Turn it back to `OFF` in `⚙` if that happens.
- **No 3X Frame Gen or Ray Tracing:** Apple's `MTLFXFrameInterpolator` only exposes `2X`, and UE4.27's macOS build ships with empty `RHIRayTrace*` stubs.
- **Metal HUD won't hide:** If `METAL HUD: OFF` in `⚙` leaves Apple's overlay on screen, turn off **Settings → Developer → Show Graphics HUD** in iOS.

## Layout

- `source/shims/` — Obj-C shims (`AppKit`, `Metal4FX`, `Frame Gen`, `CoreAudio`, `AudioToolbox`, `IOKit`, `CoreGraphics`, `libSystem`)
- `patcher/` — Native SwiftUI `StrayIOSPatcher.app` source and build script
- `scripts/` — CLI patcher, shim compiler, binary patcher, and helpers
- `configs/` — `Engine.ini`, `GameUserSettings.ini`, `Info.plist`, and entitlements templates

Curious about the crash hunts and binary notes behind this? Everything lives over in [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research). Built on top of [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) by Ross Fisher (MIT).
