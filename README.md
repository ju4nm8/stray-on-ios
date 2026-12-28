# Stray on iOS

[![Latest Release](https://img.shields.io/github/v/release/ju4nm8/stray-on-ios?label=Download%20Patcher&color=ff8800)](https://github.com/ju4nm8/stray-on-ios/releases/latest)
[![iOS Shims CI](https://github.com/ju4nm8/stray-on-ios/actions/workflows/ios-build.yml/badge.svg)](https://github.com/ju4nm8/stray-on-ios/actions/workflows/ios-build.yml)

**Play your own legally purchased macOS copy of *Stray* (UE4 4.27.2) on iPhone** at **2K fullscreen (`1912×880`, 19.5:9)** using native **Apple `Metal4FX` (`BRNetV3`)** upscaling, optional hardware **`MTLFXFrameInterpolator` `2X`** (iOS 27+), full audio, saves, persistent graphics settings, and a **4-theme touch HUD** (with physical controller auto-hide).

> **Current status (`v1.0.1` / `test93`):** Ready to play on **iPhone 17 Pro Max (A19 Pro)** at **56–64 FPS** (`native=44–61 + fg=1–13`, `0` crashes). No game files, assets, or certificates are distributed here.

[En español](README.es.md) · [**Download Latest Release**](https://github.com/ju4nm8/stray-on-ios/releases/latest) · [Project Status](PROJECT_STATUS.md) · [Build Report](docs/PLAYABLE_BUILD_STATUS.md) · [Roadmap](ROADMAP.md) · [Architecture](docs/ARCHITECTURE.md)

---

## Quick Start (Download & Play)

### Requirements
- A **legally purchased macOS ARM64 copy of `Stray.app`**
- A Mac with **Xcode** (iphoneos SDK) and an **Apple Development** signing certificate
- An **iPhone** (ARM64, iOS 17+; **iPhone 17 Pro Max / A19 Pro** recommended for `Metal4FX` & Frame Gen `2X`)
- Recommended: a provisioning profile with `com.apple.developer.kernel.increased-memory-limit` for large chapters (see [`configs/entitlements.template.plist`](configs/entitlements.template.plist))

### 4 Steps
1. **Convert your macOS `Stray.app` to an iOS layout** using [`macos-on-ios-public`](https://github.com/zorrobyte/macos-on-ios-public):
   ```bash
   git clone https://github.com/zorrobyte/macos-on-ios-public.git
   python3 macos-on-ios-public/scripts/convert_app.py "/path/to/Stray.app" ./Stray-iOS.app com.example.strayios
   ```
2. **Download [`Stray-on-iOS-Patcher-v1.0.1.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)** and unzip it.
3. **Double-click `StrayIOSPatcher.app`** (works standalone from any folder) — pick your converted `Stray-iOS.app`, choose your `Apple Development` certificate, optional `entitlements.plist`, and your connected iPhone from the dropdowns.
   - *(Or run via CLI: `./scripts/install_stray_ios.sh --app ./Stray-iOS.app --patch-binary --sign "Apple Development: ..." --deploy --device "<UDID>"`.)*
4. **Launch on iPhone** and enjoy! Open **`⚙`** (top-right) to customize HUD themes, sensitivity, labels, Metal HUD, and **`FRAME GEN: OFF (NATIVO)` ↔ `2X (A19)`**.

> **Tip (Metal HUD):** If Apple's Metal HUD stays visible when `METAL HUD: OFF` is set inside `⚙`, disable the global iOS switch in **Settings → Developer → Show Graphics HUD**.

---

## 1. Project Overview & Scope

This repository documents an independent technical experiment exploring whether the compiled ARM64 macOS release of **Stray** (built on Unreal Engine 4.27.2) can be executed inside an iOS application container on a physical iPhone 17 Pro Max using userspace compatibility shims derived from [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) by Ross Fisher.

The game binary (`Stray-Mac-Shipping`) remains the original macOS Mach-O executable. The experiment uses binary platform header adaptation (`LC_BUILD_VERSION`), dynamic library load path adjustments, and runtime shims (`AppKit` -> `UIKit`, synthetic `IOKit` GPU discovery, and Metal storage mode translation) to bridge platform differences.

```mermaid
flowchart TD
    subgraph MachO["macOS Game Executable (Stray-Mac-Shipping)"]
        UE4["Unreal Engine 4.27 Core"]
        RHI["Metal SM5 Dynamic RHI (SF_METAL_SM5)"]
        PhysX["NVIDIA PhysX 3.4 Runtime"]
        Game["Hk_project Blueprints (Nativized ARM64)"]
    end

    subgraph Shims["Userspace Compatibility Shims"]
        AppKit["libShim_AppKit.dylib<br/>(NSWindow -> UIWindow, 16:9 Viewport, Texture Views)"]
        IOKit["libShim_IOKit.dylib<br/>(Synthetic Apple A19 Pro GPU Registry)"]
        LibSys["libShim_libSystem.dylib<br/>(VFS Case Folding, ICU Table Redirect)"]
    end

    subgraph iOS["iOS System Frameworks (Darwin / iOS 17+)"]
        Metal["Metal.framework (Apple Silicon A19 Pro GPU)"]
        UIKit["UIKit & CAMetalLayer"]
        GC["GameController.framework (DualShock 4 & Touch)"]
    end

    UE4 --> Shims
    RHI --> Metal
    AppKit --> UIKit
    IOKit --> Metal
    LibSys --> iOS
    Game --> GC
```

---

## 2. Current Engineering Status (Tests 43 to 93)

### Working & Verified on iPhone 17 Pro Max (`test93`)
- **2K Fullscreen + Native Apple `Metal4FX` (`BRNetV3`):** Renders at `1282×590 → 1912×880` (`19.5:9`) with **zero black `NaN` blocks**, sharp moving cat silhouettes, `GFur=8`, `r.ViewDistanceScale=1.75`, and `16×` anisotropic filtering.
- **Hardware `MTLFXFrameInterpolator` (`2X`, iOS 27+):** Toggleable live inside `⚙` (**`FRAME GEN: OFF (NATIVO)` ↔ `FRAME GEN: 2X (A19)`**) with on-screen toast, triple-buffered aligned snapshots, `requiresPrevColorTexture = NO`, first-frame `shouldResetHistory = YES`, and CB error tripwire. Verified crash-free in `test93` at **56–64 FPS** (`native=44–61 + fg=1–13`).
- **Full World, Audio & Persistence:** Animated cats, shadows, foliage, puddles, rain, CoreAudio/AudioToolbox sound, and persistent `GameUserSettings.ini` (native Stray graphics options save and apply across restarts).
- **Zero Debug Overrides:** `Info.plist` ships clean (`SHIMAutoStartGame=false`, `SHIMCaptureFrames=false`, `SHIMControllerReplay=false`, `MetalHudEnabled=false`).
- **Plug-and-Play Helper Tools:** Use `scripts/install_stray_ios.sh`, `scripts/apply_binary_patches.py`, and the macOS `StrayIOSPatcher.app` release archive with your own legally purchased macOS `Stray.app`.

### Known Limits
- Apple's official `MTLFXFrameInterpolator` API on iOS 27 only supports **2X** midpoint interpolation (no native `3X` mode).
- UE4.27 macOS `MetalRHI` contains empty `RHIRayTrace*` stubs, so hardware ray tracing is not available in the shipping binary.
- If Apple's Metal Performance HUD still appears when `METAL HUD: OFF` in `⚙`, disable iOS's global switch: **Settings → Developer → Show Graphics HUD**.

See [the device build report](docs/PLAYABLE_BUILD_STATUS.md) for full `test43–test93` details.

---

## 3. Engineering Progression (9 Stages)

| Stage | Milestone | Status | Verified Evidence |
|---|---|---|---|
| **Stage 1** | **Process Stability & Launch** | **PASS** | Automated watchdog execution, zero crash on startup. |
| **Stage 2** | **Unreal Engine Initialization** | **PASS** | `FEngineLoop::AppInit` completed; ICU tables loaded. |
| **Stage 3** | **Metal & RHI Initialization** | **PASS** | `GDynamicRHI` alive; `SF_METAL_SM5` active. |
| **Stage 4** | **First Screen Rendering** | **PASS** | 16:9 centered presentation to `CAMetalLayer` at 60 FPS. |
| **Stage 5** | **Scene Geometry & Character** | **PLAYABLE** | Cat, fur, foliage, and world geometry render in gameplay. |
| **Stage 6** | **Materials, Textures & Lighting** | **WORKING, TUNED** | Lighting and temporal artifacts improved; scene-specific visual differences remain. |
| **Stage 7** | **Audio Pipeline** | **WORKING** | CoreAudio and AudioToolbox compatibility shims are included in the tested build. |
| **Stage 8** | **Input Controls & Gameplay** | **PLAYABLE** | Touch HUD and physical controller input work; HUD settings persist. |
| **Stage 9** | **Performance & Thermals** | **IN PROGRESS** | About 16–27 FPS in dense courtyard runs and 50–60 FPS in lighter views. |

---

## 4. Community & Technical Help

We are actively seeking insights from graphics programmers and reverse engineers experienced with **UE4 Metal RHI** and **deferred shading models**.

- 📖 **In-Depth Technical Report:** [community/REDDIT_TECHNICAL_HELP.md](community/REDDIT_TECHNICAL_HELP.md)
- 💬 **Reddit Community Draft:** [community/REDDIT_POST.md](community/REDDIT_POST.md)
- 🔬 **Sanitized Diagnostics & Binary Traces:** [community/diagnostics/](community/diagnostics/)
  - `test33_metal_rhi_init.log` — First Metal SM5 RHI initialization log.
  - `test37_clean_3d_render.log` — 25-33 FPS 3D level rendering log.
  - `test40_bone_probe_trace.txt` — Binary probe trace disproving bone limit check failure.
  - `test41_silhouette_analysis.md` — Forensic analysis of cat silhouette rasterization.
  - `binary_cave_disassembly.txt` — ARM64 disassembly of hooks and caves.
  - `Engine.sanitized.ini` — Verified baseline configuration preserving plugin content paths.

---

## 5. Building the Shims

You can build all dynamic library shims locally on macOS with Xcode command-line tools:

```bash
# Build shims targeting arm64-apple-ios17.0
./scripts/compile_shims.sh build/shims
```

Or inspect our automated CI build pipeline:
- `.github/workflows/ios-build.yml` — Automated compilation and symbol verification on `macos-14` runners.
- `.github/workflows/ios-diagnostics.yml` — Automated configuration syntax and repository cleanliness checks.

---

## 6. Upstream & Publishing Scope

- **Upstream Project:** Compatibility infrastructure is based on [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) by Ross Fisher (MIT License).
- **Non-Distribution Policy:** This repository does NOT contain copyrighted game assets, executables, PAK files, or Apple developer provisioning profiles. See [PUBLISHING-SCOPE.md](PUBLISHING-SCOPE.md).
