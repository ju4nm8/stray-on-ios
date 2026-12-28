# Playable Build Status (`test43`–`test93`)

**Last verified:** 2026-12-28 (`test93`)  
**Status:** Practically ready to play on iPhone 17 Pro Max (`iPhone18,2`, 12 GB RAM, A19 Pro / `AGXMetalG18P`, iOS 27.4).

The original macOS ARM64 build of *Stray* (UE4 4.27.2, `Stray-Mac-Shipping`) runs full 3D gameplay on iPhone 17 Pro Max using our compatibility shims, targeted ARM64 binary patches, and UE4 INI tuning. No game binaries, assets, PAK files, signing credentials, or personal device identifiers are included in this repository.

## Summary of verified results (`test93`)

- **Resolution & Upscaling:** **2K fullscreen (`1912×880`, 19.5:9)** using native **Apple A19 Pro `Metal4FX` (`_MFXTemporalScalingEffectV4` / `BRNetV3`)** temporal upscaling from `1282×590` (`67%` Quality), with `r.TemporalAAFilterSize=0.75`, `r.Tonemapper.Sharpen=0.48–0.50`, `GFur=8`, `r.ViewDistanceScale=1.75`, and `16×` anisotropic filtering.
- **Hardware Frame Generation (`2X`):** **`MTLFXFrameInterpolator` (iOS 27+)** toggleable live from `⚙` (**`FRAME GEN: OFF (NATIVO)` ↔ `FRAME GEN: 2X (A19)`**) with orange active state and toast notification.
- **Performance:** **`56–64 FPS` presented (`native=44–61 + fg=1–13`)** in `test93` (`test89` sewer scene: `60–64 FPS`, `GPU: 13.52 ms`, `3.78 GB` free RAM).
- **Stability:** **0 `LowLevelFatalError`, 0 `PageFault`, 0 `SHIM FAULT`, 0 `TRIPWIRE`**, `3.5–3.8 GB` free RAM under `increased-memory-limit`.
- **Visuals & Audio:** Zero black `NaN` blocks, zero floating `(B)` icons, zero sewer black box, CoreAudio/AudioToolbox sound, saves, and 4-theme touch HUD with controller auto-hide.
- **Settings Persistence:** Native Stray graphics options (`ScalingSolution`, `ScreenPercentage`, `sg.*`, `Sharpness`, `SteamDeck*Quality`) persist cleanly in `Library/Preferences/Stray/MacNoEditor/GameUserSettings.ini`.

## Key breakthroughs (`test71`–`test93`)

1. **`Metal4FX` (`BRNetV3`) unleashed:** Reverse-engineered Stray's `FMFXTemporalUpscaler::AddPasses`, fixed `autoExposureEnabled=YES` and `requiresSynchronousInitialization=YES` in `ShimMFXNewTemporalScaler`, and verified `zeroBlocksHealed=0`.
2. **A19 TBDR performance tuning:** Added `r.MinScreenRadiusForDepthPrepass=0.40`, `r.StaticMeshLODDistanceScale=2.30`, trimmed microscopic foliage (`foliage.MinimumScreenSize=0.050`, `DensityScale=0.38`, `LODDistanceScale=0.25`, `MaxTrianglesToRender=520000`, `grass.densityScale=0.32`), CSM shadow `512`, and `r.Streaming.PoolSize=2048` (`FullyLoadUsedTextures=0`).
3. **`MTLFXFrameInterpolator` stability fixes (`test86`–`test93`):**
   - Fixed recursive lock aborts (`gTlsInMetalFXEncode` + `gTlsInFgCommit` guards).
   - Upgraded to triple-buffered rings (`CleanColor`, `RealHold`, `DepthSnap`, `MotionSnap`, `Depth252`, `UiComp`, `Output`), full-aligned `1284×592` depth/motion snapshots, and `framebufferOnly` guards.
   - Enabled iOS 27+ `requiresPrevColorTexture = NO` and fixed the first-frame crash via `gFgNeedHistoryReset = YES` on enable, interpolator creation, and `dt > 65ms` loading spikes.
   - Added CB error tripwire (`SHIM A19 FG TRIPWIRE`) dispatching `NSUserDefaults` writes to `main_queue`.
4. **Bink video shader self-test:** Verified all 3 embedded macOS `metalfe-902.1.49` `MTLB` blobs and `BinkTexPipeline` (`BGRA8Unorm`) compile `OK err=(null)` on A19 Pro / iOS 27.4.
5. **Clean production `Info.plist` & `Engine.ini`:** `SHIMAutoStartGame=false`, `SHIMCaptureFrames=false`, `SHIMControllerReplay=false`, `MetalHudEnabled=false`; removed stale/locked `Engine.ini` CVars (`mfx.*`, `r.SSR.Quality`, `r.AmbientOcclusionLevels`, `r.EyeAdaptationQuality`, `r.LightShaftQuality`, `r.DetailMode`, `r.TranslucencyLightingVolumeDim`, `r.FoliageMinimumScreenSize`).

## Known limitations

- Apple's `MTLFXFrameInterpolator` SDK (`iOS 27.3 / 27.4`) only supports **2X** midpoint interpolation (no native `3X` API).
- UE4.27 macOS `MetalRHI` `RHIRayTrace*` methods are 4-byte `ret` stubs; hardware ray tracing is unavailable.
- iOS's global **Settings → Developer → Show Graphics HUD** toggle overrides per-app `developerHUDProperties = nil` when ON.

## Plug-and-play setup for your own copy

1. Obtain your own legal macOS ARM64 copy of *Stray* and convert it using `macos-on-ios-public` / `scripts/convert_app.py`.
2. Double-click **`StrayIOSPatcher.app`** (from the GitHub Release zip) **or** run:
   ```bash
   ./scripts/install_stray_ios.sh \
     --app "/path/to/converted/Stray.app" \
     --patch-binary \
     --sign "Apple Development: Your Name (TEAMID)" \
     --entitlements "/path/to/entitlements.plist" \
     --deploy --device "<YOUR-IPHONE-UDID>"
   ```
3. See `configs/entitlements.template.plist` for the `increased-memory-limit` entitlement template.
