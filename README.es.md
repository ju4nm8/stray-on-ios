# Stray en iOS — Investigación de Compatibilidad Técnica

> **Estado actual del proyecto (diciembre de 2026):** Stray es prácticamente jugable en un iPhone físico. El ejecutable macOS ARM64 corre durante el juego con el gato y su pelaje, vegetación, iluminación, agua, audio, partidas guardadas y controles táctiles. El rendimiento y la calidad visual cambian según la escena. Consulta el [estado del proyecto](PROJECT_STATUS.md) y el [informe de la build en dispositivo](docs/PLAYABLE_BUILD_STATUS.md).

Este repositorio documenta un port experimental de compatibilidad. No distribuye ejecutables del juego ni assets propietarios.

[In English](README.md) · [Estado del Proyecto](PROJECT_STATUS.md) · [Hoja de Ruta](ROADMAP.md) · [Ayuda Técnica y Reddit](community/REDDIT_TECHNICAL_HELP.md) · [Arquitectura](docs/ARCHITECTURE.md)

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

## 2. Estado Actual de la Ingeniería (Tests 43 a 70)

### Funciona en las pruebas recientes en dispositivo
- El ejecutable macOS ARM64 original corre durante el juego con el renderizador Metal SM5 de Unreal Engine.
- Se renderizan el gato animado, GFur, vegetación, agua, iluminación y sombras.
- Funcionan los controles táctiles y los mandos físicos. El HUD ofrece cuatro temas, sensibilidad y opacidad ajustables, modo de pantalla completa y etiquetas opcionales.
- La build local incluye shims de compatibilidad para audio y datos persistentes de partidas/configuración.
- La configuración probada de TAA elimina los pequeños bloques negros anteriores. Los contadores monitorizados de Metal marcaron cero fallos en las pruebas 56–69.

### Aspectos por pulir
- El rendimiento depende de la escena: las pruebas recientes del patio denso midieron aproximadamente 16–27 FPS; vistas más ligeras alcanzaron 50–60 FPS.
- Aún aparecen ocasionalmente indicadores `(B)` flotantes y diferencias visuales.
- Se ejecuta el binario macOS original mediante una capa de compatibilidad específica del dispositivo; no es una recompilación nativa para iOS.

Consulta el [informe de la build en dispositivo](docs/PLAYABLE_BUILD_STATUS.md) para ver los cambios de las pruebas 43–70 y los problemas restantes.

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
