# Stray on iOS — Technical Compatibility Research

> **Current project status (December 2026):** Stray is practically playable on physical iPhone hardware. The macOS ARM64 executable runs through gameplay with the cat and fur, foliage, lighting, water, audio, saves, and touch controls. Performance and visual quality still vary by scene. See [the current status](PROJECT_STATUS.md) and [device build report](docs/PLAYABLE_BUILD_STATUS.md).

This repository documents an experimental compatibility port. It does not distribute game executables or proprietary assets.

[En español](README.es.md) · [Project Status](PROJECT_STATUS.md) · [Development Roadmap](ROADMAP.md) · [Technical Help & Reddit](community/REDDIT_TECHNICAL_HELP.md) · [Architecture](docs/ARCHITECTURE.md)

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

## 2. Current Engineering Status (Tests 43 to 70)

### Working in the latest device runs
- The original macOS ARM64 executable runs through gameplay with Unreal Engine's Metal SM5 renderer.
- Animated cat meshes, GFur, foliage, water, lighting, and shadows render in the 3D world.
- Touch controls and physical game controllers work. The HUD supports four themes, adjustable camera sensitivity and opacity, fullscreen layout, and optional button labels.
- Audio compatibility shims and persistent save/configuration data are part of the local build.
- The tested temporal-AA configuration removes the earlier small black blocks. Monitored Metal resource and shader counters reported zero failures in tests 56–69.

### Remaining rough edges
- Performance varies by scene: recent dense courtyard runs measured roughly 16–27 FPS, while lighter views reached about 50–60 FPS.
- Occasional floating `(B)` interaction prompts and visual differences remain.
- This uses the original macOS executable through a device-specific compatibility layer; it is not a native iOS recompile.

See [the device build report](docs/PLAYABLE_BUILD_STATUS.md) for test 43–70 changes and remaining issues.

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
