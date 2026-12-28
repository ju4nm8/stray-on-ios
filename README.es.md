# Stray en iOS

[![Última Release](https://img.shields.io/github/v/release/ju4nm8/stray-on-ios?label=Descargar%20Patcher&color=ff8800)](https://github.com/ju4nm8/stray-on-ios/releases/latest)
[![iOS Shims CI](https://github.com/ju4nm8/stray-on-ios/actions/workflows/ios-build.yml/badge.svg)](https://github.com/ju4nm8/stray-on-ios/actions/workflows/ios-build.yml)

**Juega tu propia copia legal de macOS de *Stray* (UE4 4.27.2) en iPhone** a **2K pantalla completa (`1912×880`, 19.5:9)** con **`Metal4FX` (`BRNetV3`)** nativo, **`MTLFXFrameInterpolator` `2X`** opcional por hardware (iOS 27+), audio completo, guardados, ajustes gráficos persistentes y **HUD táctil con 4 temas** (auto-oculta al conectar mando físico).

> **Estado actual (`v1.0.1` / `test93`):** Listo para jugar en **iPhone 17 Pro Max (A19 Pro)** a **56–64 FPS** (`native=44–61 + fg=1–13`, `0` crashes). No se distribuyen archivos del juego, assets ni certificados.

[In English](README.md) · [**Descargar Última Release**](https://github.com/ju4nm8/stray-on-ios/releases/latest) · [Estado del Proyecto](PROJECT_STATUS.md) · [Informe en Dispositivo](docs/PLAYABLE_BUILD_STATUS.md) · [Hoja de Ruta](ROADMAP.md) · [Arquitectura](docs/ARCHITECTURE.md)

---

## Inicio Rápido (Descargar y Jugar)

### Requisitos
- Tu propia copia **legal de macOS ARM64 de `Stray.app`**
- Un Mac con **Xcode** (SDK `iphoneos`) y un certificado **Apple Development**
- Un **iPhone** (ARM64, iOS 17+; **iPhone 17 Pro Max / A19 Pro** recomendado para `Metal4FX` y Frame Gen `2X`)
- Recomendado: perfil con `com.apple.developer.kernel.increased-memory-limit` para capítulos grandes (ver [`configs/entitlements.template.plist`](configs/entitlements.template.plist))

### 4 Pasos
1. **Convierte tu `Stray.app` de macOS a layout iOS** usando [`macos-on-ios-public`](https://github.com/zorrobyte/macos-on-ios-public):
   ```bash
   git clone https://github.com/zorrobyte/macos-on-ios-public.git
   python3 macos-on-ios-public/scripts/convert_app.py "/ruta/a/Stray.app" ./Stray-iOS.app com.ejemplo.strayios
   ```
2. **Descarga [`Stray-on-iOS-Patcher-v1.0.1.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)** y descomprímelo.
3. **Haz doble clic en `StrayIOSPatcher.app`** (funciona desde cualquier carpeta): elige tu `Stray-iOS.app` convertido, selecciona tu certificado `Apple Development`, `entitlements.plist` opcional y tu iPhone conectado en los desplegables.
   - *(O por terminal: `./scripts/install_stray_ios.sh --app ./Stray-iOS.app --patch-binary --sign "Apple Development: ..." --deploy --device "<UDID>"`.)*
4. **Ábrelo en el iPhone** y disfruta. En **`⚙`** (arriba a la derecha) ajustas tema del HUD, sensibilidad, etiquetas, Metal HUD y **`FRAME GEN: OFF (NATIVO)` ↔ `2X (A19)`**.

> **Tip (Metal HUD):** Si el HUD de Metal de Apple sigue visible aunque pongas `METAL HUD: OFF` en `⚙`, apaga el ajuste global en **Ajustes → Desarrollador → Mostrar HUD de gráficos**.

---

## 1. Alcance y Visión General

Este repositorio documenta un experimento técnico independiente que investiga si el ejecutable comercial ARM64 para macOS de **Stray** (desarrollado en Unreal Engine 4.27.2) puede ejecutarse dentro del sandbox de una aplicación iOS en hardware físico Apple Silicon (iPhone 17 Pro Max), utilizando capas de compatibilidad en espacio de usuario derivadas de [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) por Ross Fisher.

El binario del juego (`Stray-Mac-Shipping`) se mantiene como el ejecutable Mach-O original de macOS. El experimento utiliza adaptación de cabeceras de plataforma Mach-O (`LC_BUILD_VERSION`), ajuste de rutas de carga dinámica (RPATHs) y shims en tiempo de ejecución (`AppKit` -> `UIKit`, registro sintético de GPU en `IOKit` y traducción de modos de memoria Metal).

```mermaid
flowchart TD
    subgraph MachO["Binario macOS Original (Stray-Mac-Shipping)"]
        UE4["Unreal Engine 4.27 Core"]
        RHI["Metal SM5 Dynamic RHI (SF_METAL_SM5)"]
        PhysX["NVIDIA PhysX 3.4 Runtime"]
        Game["Hk_project Blueprints (ARM64 Nativos)"]
    end

    subgraph Shims["Shims de Compatibilidad en Espacio de Usuario"]
        AppKit["libShim_AppKit.dylib<br/>(NSWindow -> UIWindow, Viewport 16:9, Texture Views)"]
        IOKit["libShim_IOKit.dylib<br/>(Registro sintético GPU Apple A19 Pro)"]
        LibSys["libShim_libSystem.dylib<br/>(Case Folding VFS, Redirección ICU)"]
    end

    subgraph iOS["Frameworks del Sistema iOS (Darwin / iOS 17+)"]
        Metal["Metal.framework (Apple Silicon A19 Pro GPU)"]
        UIKit["UIKit & CAMetalLayer"]
        GC["GameController.framework (DualShock 4 y Táctil)"]
    end

    UE4 --> Shims
    RHI --> Metal
    AppKit --> UIKit
    IOKit --> Metal
    LibSys --> iOS
    Game --> GC
```

---

## 2. Estado Actual de la Ingeniería (Tests 43 a 93)

### Funciona y Verificado en iPhone 17 Pro Max (`test93`)
- **2K Pantalla Completa + `Metal4FX` (`BRNetV3`) Nativo:** Renderiza `1282×590 → 1912×880` (`19.5:9`) con **0 bloques negros `NaN`**, silueta nítida del gato en movimiento, `GFur=8`, `r.ViewDistanceScale=1.75` y filtrado anisotrópico `16×`.
- **`MTLFXFrameInterpolator` (`2X`, iOS 27+) por Hardware:** Activable en vivo desde `⚙` (**`FRAME GEN: OFF (NATIVO)` ↔ `FRAME GEN: 2X (A19)`**) con toast en pantalla, snapshots triple-buffered/alineados, `requiresPrevColorTexture = NO`, `shouldResetHistory = YES` en el primer frame y tripwire automático. Verificado sin crashes en `test93` a **56–64 FPS** (`native=44–61 + fg=1–13`).
- **Mundo Completo, Audio y Persistencia:** Gatos animados, sombras, vegetación, charcos, lluvia, audio CoreAudio/AudioToolbox y `GameUserSettings.ini` persistente (los ajustes gráficos nativos de Stray sí se guardan).
- **Flags de Producción Limpios:** `SHIMAutoStartGame=false`, `SHIMCaptureFrames=false`, `SHIMControllerReplay=false`, `MetalHudEnabled=false`.
- **Herramientas Plug & Play:** Incluye `scripts/install_stray_ios.sh`, `scripts/apply_binary_patches.py` y el asistente macOS `StrayIOSPatcher.app` (en Releases) para aplicar el parche a tu propia copia legal de `Stray.app`.

### Límites Conocidos
- La API oficial `MTLFXFrameInterpolator` de Apple en iOS 27 solo soporta interpolación **`2X`** (no existe modo `3X` nativo).
- En `Stray-Mac-Shipping` (UE4.27), `RHIRayTrace*` son stubs vacíos (`ret`), por lo que no hay ray tracing por hardware.
- Si el Metal Performance HUD sigue saliendo con `METAL HUD: OFF` en `⚙`, apaga el ajuste global de iOS: **Ajustes → Desarrollador → Mostrar HUD de gráficos**.

Consulta el [informe de la build en dispositivo](docs/PLAYABLE_BUILD_STATUS.md) para el detalle completo `test43–test93`.

---

## 3. Matriz de Fases de Desarrollo (9 Etapas)

| Etapa | Hito | Estado | Evidencia Verificada |
|---|---|---|---|
| **Etapa 1** | **Estabilidad de Proceso y Lanzamiento** | **SUPERADA** | Watchdog automatizado, cero cierres abruptos al arrancar. |
| **Etapa 2** | **Inicialización de Unreal Engine** | **SUPERADA** | `FEngineLoop::AppInit` completado; tablas ICU cargadas. |
| **Etapa 3** | **Inicialización de Metal y RHI** | **SUPERADA** | `GDynamicRHI` vivo; `SF_METAL_SM5` activo. |
| **Etapa 4** | **Primera Salida Visual en Pantalla** | **SUPERADA** | Presentación 16:9 centrada en `CAMetalLayer` a 60 FPS. |
| **Etapa 5** | **Geometría del Escenario y Personaje** | **JUGABLE** | El gato, el pelaje, la vegetación y el escenario se renderizan durante el juego. |
| **Etapa 6** | **Materiales, Texturas e Iluminación** | **FUNCIONA, AJUSTADO** | Mejoraron la iluminación y los artefactos temporales; quedan diferencias según la escena. |
| **Etapa 7** | **Pipeline de Audio** | **FUNCIONA** | La build probada incluye shims de compatibilidad CoreAudio y AudioToolbox. |
| **Etapa 8** | **Controles y Jugabilidad** | **JUGABLE** | Funcionan los controles táctiles y mandos físicos; las opciones del HUD persisten. |
| **Etapa 9** | **Rendimiento y Térmica** | **EN PROGRESO** | Aproximadamente 16–27 FPS en el patio denso y 50–60 FPS en vistas más ligeras. |

---

## 4. Paquete Comunitario y Ayuda Técnica

Buscamos activamente recomendaciones de programadores gráficos y especialistas en ingeniería inversa de **UE4 Metal RHI** y **modelos de sombreado diferido**:
- 📖 **Informe Técnico Detallado:** [community/REDDIT_TECHNICAL_HELP.md](community/REDDIT_TECHNICAL_HELP.md)
- 💬 **Borrador para Reddit:** [community/REDDIT_POST.md](community/REDDIT_POST.md)
- 🔬 **Diagnósticos y Trazas Binarias:** [community/diagnostics/](community/diagnostics/)

---

## 5. Compilación de los Shims

Para compilar las librerías dinámicas de compatibilidad en macOS con Xcode:

```bash
# Compilar shims para arm64-apple-ios17.0
./scripts/compile_shims.sh build/shims
```

O revise los flujos automatizados de GitHub Actions:
- `.github/workflows/ios-build.yml` — Compilación y validación de símbolos en runners `macos-14`.
- `.github/workflows/ios-diagnostics.yml` — Validación estática de configuraciones y limpieza del repositorio.
