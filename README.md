# Stray on iOS

[![Download](https://img.shields.io/github/v/release/ju4nm8/stray-on-ios?label=download&color=ff8800)](https://github.com/ju4nm8/stray-on-ios/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/ju4nm8/stray-on-ios/ios-build.yml?branch=main&label=shims)](https://github.com/ju4nm8/stray-on-ios/actions/workflows/ios-build.yml)

Run the macOS ARM64 version of *Stray* on an iPhone using a set of iOS compatibility shims and a small macOS patcher app.

This doesn't include a copy of the game — you need to own *Stray* on macOS.

[Español](README.es.md) · [Latest Release](https://github.com/ju4nm8/stray-on-ios/releases/latest) · [Changelog](CHANGELOG.md) · [Research & Logs](https://github.com/ju4nm8/stray-ios-research)

---

## What works

Tested on an iPhone 17 Pro Max (A19 Pro):

- Runs at **1912×880** fullscreen using Apple's **Metal4FX** upscaler (1282×590 internal).
- Optional **MetalFX Frame Gen 2X** toggle on iOS 27+ (hits **56–64 FPS** in gameplay; ~36–45+ FPS native in heavy areas, 60 FPS in menus and lighter tunnels).
- Full audio, saves, cat fur (`GFur` capped to 8 shells), foliage, lighting, water, and shadows.
- In-game graphics settings save normally.
- Touch controls with 4 themes, adjustable sensitivity/opacity, and optional button labels. Automatically hides when you connect a physical controller.

## How to install

You'll need a Mac with Xcode (iphoneos SDK), an Apple Development certificate, and an iPhone on iOS 17+ (A19 Pro recommended for Metal4FX and Frame Gen). If you have a profile with `increased-memory-limit`, pass it in step 3 so big chapters don't hit iOS memory limits (`configs/entitlements.template.plist`).

1. **Convert your macOS `Stray.app`** with [`macos-on-ios-public`](https://github.com/zorrobyte/macos-on-ios-public):
   ```bash
   git clone https://github.com/zorrobyte/macos-on-ios-public.git
   python3 macos-on-ios-public/scripts/convert_app.py "/path/to/Stray.app" ./Stray-iOS.app com.example.strayios
   ```
2. **Download [`Stray-on-iOS-Patcher-v1.0.1.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)** and unzip it.
3. **Open `StrayIOSPatcher.app`** (you can move it anywhere on your Mac). It asks for your converted `Stray-iOS.app`, lets you pick your signing certificate, an optional `entitlements.plist`, and your connected iPhone from dropdown menus.
   - Prefer the terminal?
     ```bash
     ./scripts/install_stray_ios.sh \
       --app ./Stray-iOS.app \
       --patch-binary \
       --sign "Apple Development: Your Name (TEAMID)" \
       --entitlements /path/to/entitlements.plist \
       --deploy --device "<UDID>"
     ```
4. **Launch on your iPhone.** Tap **`⚙`** in the top-right corner to change HUD themes, sensitivity, labels, Metal HUD, or toggle Frame Gen (`OFF` / `2X`).

## Known Bugs

- **Pipe fall cutscene into the sewers (untested fix):** At the end of the outside-world section, when the cat walks across the pipe, the screen distorts and falls into the sewers (`Bink_InsideTheWall_Falling_ZONE.bk2`) before the next cutscene returns control. That transition can show a black box or glitch/skip. The fix note is logged here, **but it has not been tested or confirmed on device yet**.
- **Frame Gen 2X on iOS 27.4 beta:** Works in `test93`, though MetalFX Frame Interpolator can still throw occasional GPU faults on scene transitions in some beta builds. If you hit a crash while loading, switch it back to `OFF` in `⚙`.
- **No 3X Frame Gen or Ray Tracing:** Apple's `MTLFXFrameInterpolator` API only supports `2X`, and UE4.27's macOS build ships with empty `RHIRayTrace*` stubs.
- **Metal HUD stuck on screen:** If `METAL HUD: OFF` in `⚙` doesn't hide Apple's overlay, turn off **Settings → Developer → Show Graphics HUD** in iOS.

## What's in this repo

```
source/shims/   Obj-C compatibility shims (AppKit, Metal4FX, Frame Gen, Audio, IOKit, CoreGraphics, libSystem)
scripts/        install_stray_ios.sh, compile_shims.sh, apply_binary_patches.py, convert_app.py, extract_icu.py
configs/        Engine.ini, GameUserSettings.ini, Info.plist, and entitlements templates
```

If you're curious about the crashes, binary digging, and how we got everything running, all the research notes and logs live in [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research). Built on top of [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) by Ross Fisher (MIT).
