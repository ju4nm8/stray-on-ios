# Changelog — Stray iOS Port Research

All notable changes and technical milestones for the Stray iOS compatibility project are documented in this file.

## [v1.0.1 — Standalone Patcher & Full Symbol Parity] — 2026-12-28

### Fixed
- **Full symbol parity in `scripts/compile_shims.sh`:** Added generated Obj-C stub files (`source/shims/generated/Shim_{AppKit,CoreGraphics,libSystem}.m`), fixing 61 missing symbols in `libShim_AppKit.dylib` (`123/123`) and 11 in `libShim_CoreGraphics.dylib` (`37/37`).
- **Exact `test93` binary patches in `scripts/apply_binary_patches.py`:** Removed 3 unused legacy patches and added exact original-byte verification against untouched macOS `Stray-Mac-Shipping` (`GFur=8` at `0x7959ac`/`0x795ae4` and `MaxGPUSkinBones` NOP at `0x2fd68c0`).
- **Standalone `StrayIOSPatcher.app`:** Embedded `source/`, `scripts/`, and `configs/` directly inside `Contents/Resources/payload/` so the app works from anywhere (Desktop, Downloads, Applications). Added auto-detection dropdowns for `Apple Development` signing certificates, optional `entitlements.plist`, and connected iPhones (via `devicectl --json-output`).
- **GitHub Actions CI (`.github/workflows/ios-build.yml`):** Switched retired `macos-14` runner to `macos-latest`.
- **Updated config templates:** Synced `configs/Engine.ini.template` and `configs/GameUserSettings.ini.template` to the verified `test93` baseline (`1912×880`, `MetalFX`, `ScreenPercentage=67`).
- **Hardened `scripts/install_stray_ios.sh`:** Detects unconverted raw macOS `Stray.app` bundles with clear instructions, cleans stray backup files, and handles optional entitlements cleanly.

---

## [v1.0.0 — Ready to Play (`test93`)] — 2026-12-28

### Added
- Native Apple A19 Pro **`Metal4FX` (`_MFXTemporalScalingEffectV4` / `BRNetV3`)** temporal super-resolution at **2K fullscreen (`1282×590 → 1912×880`, 19.5:9)**.
- Hardware **`MTLFXFrameInterpolator` `2X`** (iOS 27+) with live `⚙` toggle (**`FRAME GEN: OFF (NATIVO)` ↔ `FRAME GEN: 2X (A19)`**), active orange highlight, on-screen toast notification, and automatic CB error tripwire.
- Plug-and-play helper tooling: `scripts/apply_binary_patches.py`, `scripts/install_stray_ios.sh`, and `configs/entitlements.template.plist` (plus macOS `StrayIOSPatcher.app` release bundle).

### Fixed
- Fixed `MTLFXFrameInterpolator` `BIF0 page fault` crashes with triple-buffered aligned snapshots (`1284×592`), `framebufferOnly` guards, `requiresPrevColorTexture = NO`, and `gFgNeedHistoryReset = YES` on the first frame after enable/create/scene-cut (`test93`: **56–64 FPS**, **0 faults**).
- Cleaned locked/stale CVars in `Engine.ini` (`mfx.*`, `r.SSR.Quality`, `r.AmbientOcclusionLevels`, `r.EyeAdaptationQuality`, etc.) so native Stray graphics settings persist cleanly in `GameUserSettings.ini`.
- Linked `-weak_framework MetalFX` in `scripts/compile_shims.sh` and verified all 7 iOS ARM64 shims compile cleanly.
- Verified clean production `Info.plist` flags (`SHIMAutoStartGame=false`, `SHIMCaptureFrames=false`, `SHIMControllerReplay=false`, `MetalHudEnabled=false`) and `Metal HUD` reset.

---

## [Playable Device Build] — 2026-12-26

### Added
- Updated AppKit, Metal capability, IOKit, CoreGraphics, and libSystem shim sources to the current device-tested port.
- Added CoreAudio and AudioToolbox compatibility shims.
- Added a build report for tests 43–70 and updated the project status in English and Spanish.
- Added HUD themes, touch sensitivity and opacity settings, optional button labels, and fullscreen viewport notes to the current status documentation.

### Fixed
- Corrected the published build script to compile the current seven compatibility libraries, including audio shims.
- Replaced the old black-cat and missing-foliage blocker status with the current playable state and remaining performance and polish issues.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

---

## [New Cycle Baseline] — 2026-11-23

### Established
- **Clean Technical Baseline:** Reorganized public documentation to establish an evidence-based technical baseline, separating verified device results from exploratory hypotheses.
- **Documentation Archival:** Archived preliminary reports and unverified claims from previous cycles into `archive/previous-development/` to preserve historical transparency without distorting current progress.
- **Nine-Stage Roadmap:** Adopted a structured 9-stage engineering roadmap focusing sequentially on process stability, Unreal Engine initialization, Metal RHI, rendering, and gameplay.
- **Safety Watchdog Infrastructure:** Implemented automated watchdog supervision (`tools/watchdog_stray.sh`) enforcing 40–90 second execution limits to protect the physical test device against thermal buildup and memory pressure.

### Verified Milestones (Current Baseline)
- **Physical Installation:** Successful conversion, signing with Personal Team certificate, and deployment of `com.ju4nm8.strayios` to physical iPhone 17 Pro Max (iOS 27.3) via `devicectl` (exit code 0).
- **ICU Data Discovery:** Resolved the early blocking fatal error `ICU data directory was not discovered` by extracting 3,463 ICU resource files (22 MB) from `pakchunk0-MacNoEditor.pak` to `Documents/stray/StrayICU/icudt64l` and providing a shim path redirect.
- **Case-Sensitivity Bypass:** Eliminated the modal alert abort `Unreal Engine does not support running from case-sensitive file systems` via a runtime hook intercepting `NSURLVolumeSupportsCaseSensitiveNamesKey` returning `NO`.
- **Platform Hardware Spoofing:** Implemented `sysctl` intercepts for `hw.model` (`Mac16,12`) and `hw.machine` (`arm64`), causing Unreal Engine to cleanly identify the host as `Device Type: Mac16,12` and `Matched Mac as MacGame`.
- **Exit Forensics & Interception:** Implemented reentrancy-guarded hook on `_Exit` in `libShim_libSystem.dylib`, capturing call backtraces and engine global state (`GIsRequestingExit=1`, `GDynamicRHI=0x0`, `GIsRHIInitialized=0`, `GErrorHist="Fatal error!\n\n"`).

### Active Blocker
- **Early Process Termination (~3s):** Engine initiates execution on the main/game threads but terminates cleanly with exit code 1 during early initialization (`-[UE4AppDelegate runGameThread:]` -> `_Exit(1)`). Active investigation focuses on `PlatformCreateDynamicRHI` / `FMetalDynamicRHI` and plugin configuration.

---

## [Archived Exploratory Cycle] — 2026-11-05 to 2026-11-22

### Summary
- Initial feasibility exploration using the [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) compatibility framework.
- Analysis of original Mach-O headers, dynamic library dependencies, and PAK archive structure.
- Implementation of initial shims for AppKit, IOKit, CoreGraphics, and POSIX filesystem redirections.
- Exploratory runs (archived in `archive/previous-development/`) that documented preliminary hypotheses regarding rendering pipelines, texture views, and gamepad telemetry.
