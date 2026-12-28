# Stray on iOS — Project Status

**Updated:** 2026-12-28 (Test 93)  
**Status:** Practically ready to play on iPhone 17 Pro Max (A19 Pro).

The original macOS ARM64 *Stray* executable runs full 3D gameplay on iPhone 17 Pro Max using our userspace compatibility shims, targeted ARM64 binary patches, and UE4 INI tuning.

## Verified capabilities (`test93`)

- **2K fullscreen rendering (`1912×880`, 19.5:9)** powered by native **Apple A19 Pro `Metal4FX` (`BRNetV3`)** temporal upscaling (`1282×590 → 1912×880`), `GFur=8`, `r.ViewDistanceScale=1.75`, and `16×` anisotropic filtering.
- **Hardware `MTLFXFrameInterpolator` `2X` (iOS 27+)** toggleable live from `⚙` (**`FRAME GEN: OFF (NATIVO)` ↔ `FRAME GEN: 2X (A19)`**) with toast feedback, triple-buffered aligned snapshots, `requiresPrevColorTexture = NO`, first-frame `shouldResetHistory = YES`, and a CB error tripwire.
- **56–64 FPS presented (`native=44–61 + fg=1–13`)** in `test93` with **0 `LowLevelFatalError`**, **0 `PageFault`**, and **3.5–3.8 GB free RAM** (under `increased-memory-limit`).
- **Clean visuals & audio:** Zero black `NaN` blocks, zero floating `(B)` prompts, zero black sewer box, CoreAudio/AudioToolbox sound, saves, and 4-theme touch HUD with physical controller auto-hide.
- **Settings persistence & clean production flags:** Native Stray graphics options persist in `GameUserSettings.ini`; `Info.plist` ships with `SHIMAutoStartGame=false`, `SHIMCaptureFrames=false`, `SHIMControllerReplay=false`, and `MetalHudEnabled=false`.
- **Plug-and-play tooling:** `scripts/apply_binary_patches.py`, `scripts/install_stray_ios.sh`, and `configs/entitlements.template.plist` (plus the macOS `StrayIOSPatcher.app` helper in the Release archive).

## Known limitations

- Apple's `MTLFXFrameInterpolator` SDK only supports **2X** midpoint interpolation (no native `3X` API).
- UE4.27 macOS `MetalRHI` contains empty `RHIRayTrace*` stubs, so hardware ray tracing is unavailable.
- iOS's global **Settings → Developer → Show Graphics HUD** switch overrides per-app `developerHUDProperties` if enabled.

## Publishing scope

This repository contains research notes, compatibility shims, and patching/build scripts only. It does **not** contain Stray's app bundle, executable, PAK files, extracted game assets, signing credentials, or personal device identifiers. See [PUBLISHING-SCOPE.md](PUBLISHING-SCOPE.md).
