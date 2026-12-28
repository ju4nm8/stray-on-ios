<p align="center">
  <img src="assets/banner.png" alt="stray on iOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/ju4nm8/stray-on-ios/releases/latest"><strong>Download Patcher (v1.0.3)</strong></a>
  &nbsp;·&nbsp;
  <a href="README.es.md">Español</a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md">Changelog</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/ju4nm8/stray-ios-research">Research &amp; Logs</a>
</p>

Run the macOS ARM64 version of *Stray* on an iPhone using a set of compatibility shims and a native Mac patcher app. You need to own *Stray* on macOS — nothing from the game is included here.

Tested on an iPhone 17 Pro Max (A19 Pro, iOS 27.4). It runs at **56–64 FPS** in **1912×880** fullscreen with Apple's **Metal4FX** upscaler (1282×590 internal) and optional **MetalFX Frame Gen 2X**. Audio, saves, cat fur (`GFur` capped at 8 shells), foliage, lighting, water, and in-game graphics settings all work. The touch HUD comes with 4 themes and hides automatically when you connect a controller.

<p align="center">
  <img src="assets/patcher-ui.png" alt="Stray on iOS Patcher" width="660">
</p>

## How to install

What you need before starting:
- A Mac with **Xcode** installed (for the iOS SDK and signing tools) and an **Apple Development** certificate added in *Xcode → Settings → Accounts*.
- An **iPhone** on iOS 17+ connected by cable (A19 Pro recommended for Metal4FX and Frame Gen 2X).
- *(Optional, recommended)* A provisioning profile with `increased-memory-limit` enabled so bigger chapters don't hit iOS memory limits — template in [`configs/entitlements.template.plist`](configs/entitlements.template.plist).

Then it's three steps — no Terminal needed:

1. **Download [`Stray-on-iOS-Patcher-v1.0.3.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)**, unzip it, and open **`StrayIOSPatcher.app`**.
2. **Drag your `Stray.app` into the window** (straight from Steam or the Mac App Store — the app converts it to an iOS bundle automatically).
3. **Select your certificate and iPhone**, add your memory profile if you have one, and click **Convert, Sign & Install on iPhone**.

*(Prefer the command line? Run `./scripts/install_stray_ios.sh --help`.)*

Once the game opens on your phone, tap the gear icon (`⚙`) in the top-right corner anytime to switch HUD themes, camera sensitivity, button labels, Metal HUD, or Frame Gen (`OFF` / `2X`).

## Known Bugs

- **Pipe fall cutscene into the sewers (untested):** At the end of the outside-world section, when the cat walks across the pipe, the screen distorts and drops into the sewers (`Bink_InsideTheWall_Falling_ZONE.bk2`) before the next cutscene gives control back. That transition can show a black box or glitch/skip. The fix note is logged here, **but it hasn't been tested or confirmed on device yet**.
- **Frame Gen 2X on iOS 27.4 beta:** Works in `test93`, though MetalFX Frame Interpolator can still hit occasional GPU faults on scene transitions in some beta builds. Switch it back to `OFF` in `⚙` if that happens.
- **No 3X Frame Gen or Ray Tracing:** Apple's `MTLFXFrameInterpolator` API only supports `2X`, and UE4.27's macOS build ships with empty `RHIRayTrace*` stubs.
- **Metal HUD stays on screen:** If `METAL HUD: OFF` in `⚙` doesn't hide Apple's overlay, turn off **Settings → Developer → Show Graphics HUD** in iOS.

## Repo layout

- `source/shims/` — Obj-C shims (`AppKit`, `Metal4FX`, `Frame Gen`, `CoreAudio`, `AudioToolbox`, `IOKit`, `CoreGraphics`, `libSystem`)
- `patcher/` — SwiftUI source and build script for `StrayIOSPatcher.app`
- `scripts/` — CLI installer, bundled `macos-on-ios-public` converter, shim compiler, and binary patcher
- `configs/` — `Engine.ini`, `GameUserSettings.ini`, `Info.plist`, and entitlements templates

All the crash logs, binary notes, and step-by-step history behind getting this running live in [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research). Built on top of [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) by Ross Fisher (MIT).
