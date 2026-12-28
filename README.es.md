<p align="center">
  <img src="assets/banner.png" alt="stray on iOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/ju4nm8/stray-on-ios/releases/latest"><strong>Descargar Patcher (v1.0.3)</strong></a>
  &nbsp;·&nbsp;
  <a href="README.md">English</a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md">Changelog</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/ju4nm8/stray-ios-research">Investigación y Logs</a>
</p>

Corre la versión macOS ARM64 de *Stray* en un iPhone con nuestra capa de shims y un parcheador nativo para Mac. Necesitas tener *Stray* en macOS — aquí no viene nada del juego.

Probado en un iPhone 17 Pro Max (A19 Pro, iOS 27.4). Se mueve a **56–64 FPS** en **1912×880** pantalla completa usando **Metal4FX** nativo de Apple (1282×590 internos) y **MetalFX Frame Gen 2X** opcional. Funcionan el audio, las partidas guardadas, el pelaje (`GFur` ajustado a 8 capas), la vegetación, la iluminación, el agua y los ajustes gráficos dentro del juego. El HUD táctil incluye 4 temas y se oculta solo cuando conectas un mando.

<p align="center">
  <img src="assets/patcher-ui-es.png" alt="Stray on iOS Patcher" width="660">
</p>

## Cómo instalarlo

Lo que necesitas antes de empezar:
- Un Mac con **Xcode** instalado (para el SDK de iOS y la firma) y tu cuenta con certificado **Apple Development** en *Xcode → Settings → Accounts*.
- Un **iPhone** en iOS 17+ conectado por cable (recomendado A19 Pro para Metal4FX y Frame Gen 2X).
- *(Opcional, recomendado)* Un perfil con `increased-memory-limit` para evitar cierres por memoria en capítulos grandes — plantilla en [`configs/entitlements.template.plist`](configs/entitlements.template.plist).

Luego son solo tres pasos, sin tocar la Terminal:

1. **Descarga [`Stray-on-iOS-Patcher-v1.0.3.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)**, descomprímelo y abre **`StrayIOSPatcher.app`**.
2. **Arrastra tu `Stray.app` a la ventana** (directo desde Steam o la Mac App Store — la app la convierte a formato iOS automáticamente).
3. **Elige tu certificado y tu iPhone**, añade tu perfil de memoria si tienes uno y pulsa **Convertir, firmar e instalar en iPhone**.

*(Si prefieres hacerlo por consola: `./scripts/install_stray_ios.sh --help`.)*

Ya dentro del juego en el iPhone, toca el engranaje (`⚙`) arriba a la derecha cuando quieras cambiar el tema del HUD, la sensibilidad de cámara, las etiquetas, el Metal HUD o el Frame Gen (`OFF` / `2X`).

## Known Bugs

- **Cinemática de la caída del tubo a la alcantarilla (sin probar):** Al final de la zona exterior, cuando el gato cruza el tubo, la pantalla se distorsiona y cae a la alcantarilla (`Bink_InsideTheWall_Falling_ZONE.bk2`) antes de la siguiente cinemática que devuelve el control. En ese punto puede salir un cuadro negro o verse distorsionada/saltarse. La nota de arreglo queda registrada aquí, **pero todavía no ha sido probada ni confirmada en dispositivo**.
- **Frame Gen 2X en iOS 27.4 beta:** En `test93` corrió estable, aunque MetalFX Frame Interpolator aún puede dar algún fallo puntual de GPU al cargar escenas en ciertas betas. Si te pasa, ponlo en `OFF` desde `⚙`.
- **Sin Frame Gen 3X ni Ray Tracing:** La API `MTLFXFrameInterpolator` solo ofrece `2X`, y la build macOS de UE4.27 trae stubs vacíos en `RHIRayTrace*`.
- **El Metal HUD no se quita:** Si al dejar `METAL HUD: OFF` en `⚙` sigue visible, desactiva **Ajustes → Desarrollador → Mostrar HUD de gráficos** en iOS.

## Estructura

- `source/shims/` — Shims en Obj-C (`AppKit`, `Metal4FX`, `Frame Gen`, `CoreAudio`, `AudioToolbox`, `IOKit`, `CoreGraphics`, `libSystem`)
- `patcher/` — Código fuente en SwiftUI y script de compilación de `StrayIOSPatcher.app`
- `scripts/` — Instalador CLI, conversor integrado de `macos-on-ios-public`, compilador de shims y parches binarios
- `configs/` — Plantillas de `Engine.ini`, `GameUserSettings.ini`, `Info.plist` y entitlements

Si quieres ver los logs, los crashes y cómo llegamos a hacerlo funcionar paso a paso, todo el archivo técnico está en [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research). Basado en [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) de Ross Fisher (MIT).
