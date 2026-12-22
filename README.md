<div align="center">

<img src="docs/assets/app-icon.png" alt="FinderStamp App Icon" width="104" />

# FinderStamp

**Estampa stickers PNG/SVG y etiquetas visuales de estado directamente sobre las miniaturas de tus videos y carpetas en el Finder de macOS.**

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20Sonoma%20%2F%20Sequoia%20%2F%20Tahoe-111827?style=for-the-badge&logo=apple&logoColor=white)](Package.swift)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?style=for-the-badge&logo=swift&logoColor=white)](Package.swift)
[![100% Offline](https://img.shields.io/badge/100%25%20Offline-Sin%20APIs%20ni%20nube-16A34A?style=for-the-badge)](AppConfig/FinderStamp.entitlements)
[![QuickLook + CoreGraphics](https://img.shields.io/badge/Motor-QuickLook%20%2B%20CoreGraphics-2563EB?style=for-the-badge)](Sources/FinderStampCore/Engine/IconCompositor.swift)

<br />

<img src="docs/assets/hero-banner.png" alt="FinderStamp Hero Showcase" width="100%" />

</div>

---

## ¿Qué hace FinderStamp?

Cuando trabajas con decenas de clips `.mp4`, `.mov` o carpetas de entrega en el Finder, todas las miniaturas lucen igual y es imposible saber de un vistazo qué video ya se subió, cuál está en edición o cuál quedó listo en 4K.

**FinderStamp** toma la **miniatura real del video** con `QLThumbnailGenerator` (o el ícono nativo de la carpeta), estampa un sticker PNG/SVG transparente o una etiqueta de estado en **1024×1024 Retina** con `CoreGraphics` preservando proporciones y lo aplica nativamente al archivo en el Finder — **cero procesos en segundo plano una vez aplicado** y reversible en 1 clic.

<div align="center">
  <img src="docs/assets/before-after-demo.png" alt="Comparación Antes y Después en FinderStamp" width="100%" />
</div>

> **Diseño limpio:** al re-estampar un clip ya marcado, `IconCompositor` solicita explícitamente el fotograma original a QuickLook (`.thumbnail`) y en carpetas detecta `Icon\r` para **nunca apilar dos stickers uno encima del otro**.
>
> **Apps firmadas:** los bundles `.app` y `.framework` firmados no se estampan, porque un ícono personalizado invalida su firma.

---

## Cómo se usa en 3 pasos (flujo sin fricción)

```mermaid
flowchart LR
    A1["Atajo global Cmd+Shift+S"] --> B["Panel flotante FinderStamp"]
    A2["MenuBarExtra en barra de menu"] --> B
    A3["Clic derecho en Finder / Drag and Drop"] --> B
    B --> C["Vista previa en vivo (esquina + tamaño + sombra)"]
    C --> D["Clic + Enter o Doble clic en sticker"]
    D --> E["Estampado en lote 1024x1024 (QuickLook + CoreGraphics)"]
    E --> F["Deshacer en 1 clic o Cmd+Delete para restaurar original"]
```

1. **Abre y carga tu selección al instante**
   - Al ejecutar la app se abre el **panel flotante** automáticamente (además de vivir en la barra de menú y responder siempre a **`⌘⇧S`**).
   - **Sin bloqueos:** lee automáticamente tu selección actual del Finder, o puedes **arrastrar y soltar** tus videos/carpetas en la tarjeta de vista previa o pulsar **`Elegir videos o carpetas...`**.
2. **Previsualiza en tiempo real y personaliza**
   - Elige la esquina (`↖`, `↗`, `↙`, `↘`, `◎`), ajusta el tamaño relativo y activa/desactiva la sombra.
   - Selecciona cualquier sticker con el ratón o al instante con **`⌘1`–`⌘6`**.
3. **Estampa en lote en un gesto**
   - Haz **doble clic** sobre un sticker (o pulsa **`↩`**) para estampar todos los videos y carpetas seleccionados en paralelo.
   - ¿Te equivocaste de etiqueta? Pulsa **Deshacer** junto al mensaje de confirmación o **`⌘⌫`** (*Restaurar original*) para devolver la miniatura nativa de macOS.

---

## Pack Starter incluido (100% offline)

FinderStamp incluye de fábrica **4 stickers vinilo RGBA** (con `sticker-subido.png` generado con Nano Banana 3 y su pack a juego en `CoreGraphics`) más **6 etiquetas vectoriales personalizables** renderizadas con `CoreText`, y te permite importar tus propios **PNG, SVG, WebP o TIFF** simplemente arrastrándolos sobre la grilla.

| Sticker | Archivo en el bundle | Uso habitual | Badge Finder Sync |
| :---: | :--- | :--- | :--- |
| <img src="Sources/FinderStampCore/Resources/BundledStickers/sticker-subido.png" alt="Sticker Subido" width="132" /> | [`sticker-subido.png`](Sources/FinderStampCore/Resources/BundledStickers/sticker-subido.png) | Videos ya publicados o entregados | `uploaded` |
| <img src="Sources/FinderStampCore/Resources/BundledStickers/sticker-editando.png" alt="Sticker Editando" width="132" /> | [`sticker-editando.png`](Sources/FinderStampCore/Resources/BundledStickers/sticker-editando.png) | Clips o proyectos en montaje activo | `editing` |
| <img src="Sources/FinderStampCore/Resources/BundledStickers/sticker-pendiente.png" alt="Sticker Pendiente" width="132" /> | [`sticker-pendiente.png`](Sources/FinderStampCore/Resources/BundledStickers/sticker-pendiente.png) | Material en espera de revisión o corte | `pending` |
| <img src="Sources/FinderStampCore/Resources/BundledStickers/sticker-final4k.png" alt="Sticker Final 4K" width="132" /> | [`sticker-final4k.png`](Sources/FinderStampCore/Resources/BundledStickers/sticker-final4k.png) | Carpeta o máster definitivo aprobado | `approved` |

Además puedes crear nuevas **etiquetas de texto + color** al vuelo desde el botón de etiqueta (`BadgeCreatorSheet.swift`) o arrastrar archivos `.svg` (rasterizados una sola vez con `WKWebView` fuera de pantalla a PNG 1024×1024 transparente y guardados en `~/Library/Application Support/FinderStamp/Stickers/`).

### Etiquetas nativas de Finder

Al estampar un sticker de estado o una etiqueta de texto, FinderStamp añade también la **etiqueta de Finder** del mismo nombre y color (*Subido*, *Editando*, *Pendiente*, *Final 4K*...), para que puedas buscar y filtrar por estado desde el Finder o Spotlight.

- Al cambiar de estado se reemplaza solo la etiqueta que puso FinderStamp; **las tuyas nunca se tocan**. `Restaurar` la quita y `Deshacer` recupera la anterior.
- Las imágenes que importas no añaden etiqueta.
- Se desactiva en el menú **`⋯` → Añadir etiqueta de Finder**.

---

## Atajos de teclado y controles sin fricción

| Atajo / Gesto | Acción |
| :--- | :--- |
| **`⌘⇧S`** | Muestra u oculta el panel flotante desde cualquier app y actualiza la selección del Finder |
| **Doble clic** en un sticker | Selecciona y estampa inmediatamente sobre todo el lote actual |
| **`⌘1` – `⌘6`** | Selecciona al instante cualquiera de los 6 primeros stickers visibles |
| **`↩` (Enter)** | Estampa el sticker seleccionado en todos los archivos/carpetas |
| **Botón `Deshacer`** | Revierte en 1 clic la última operación (estampar o restaurar) y devuelve el ícono exacto que había antes, incluso uno propio. Disponible hasta cerrar la app |
| **`⌘⌫`** | Restaura el ícono o miniatura original de macOS (`setIcon(nil, ...)`) |
| **`⌘R`** | Refresca manualmente la selección activa del Finder |
| **Menú `⋯`** | Activa *"Cerrar ventana tras estampar"* o *"Añadir etiqueta de Finder"*, elige archivos manuales o revela la selección en Finder |
| **`Esc` / `⌘Q`** | Cierra el panel flotante (`Esc`) o sale de la aplicación (`⌘Q`) |

---

## Pruébala en 1 comando (sin necesidad de Xcode)

Solo necesitas las herramientas estándar de línea de comandos de Swift en macOS 14+:

Si ya estás dentro de la carpeta `FinderStamp/` en la terminal, ejecuta directamente:

```bash
./Scripts/run_app.sh
```

*(Si estás en la carpeta padre, entra primero con `cd FinderStamp && ./Scripts/run_app.sh`.)* Una vez compilada la primera vez, también puedes abrirla con doble clic desde el Finder en `build/FinderStamp.app`.

El script [`Scripts/run_app.sh`](Scripts/run_app.sh) compila el paquete Swift 6, arma `build/FinderStamp.app` con su `Info.plist`, `AppIcon.icns` y el bundle de stickers, lo firma ad-hoc con `codesign` y abre la aplicación automáticamente.

- Modo optimizado: `./Scripts/run_app.sh --release`
- Solo empaquetar sin abrir: `./Scripts/run_app.sh --no-open`
- Arrancar silenciosamente solo en la barra de menú: `open build/FinderStamp.app --args --background`

### Permisos del sistema (resolución rápida)

| Permiso | ¿Es obligatorio? | Para qué sirve y cómo activarlo |
| :--- | :---: | :--- |
| **Automatización → Finder** | Opcional | Permite leer con **`⌘R`** o **`⌘⇧S`** los archivos seleccionados en el Finder. Si lo deniegas, la app muestra un banner con acceso directo a *Configuración del Sistema → Privacidad y Seguridad → Automatización*, y siempre puedes usar **arrastrar y soltar** o **`Elegir videos o carpetas...`**. |
| **Accesibilidad** | **No** | El atajo global **`⌘⇧S`** usa Carbon `RegisterEventHotKey`, por lo que funciona sin pedir permiso de Accesibilidad. |
| **Red / Internet** | **No** | App 100% local y offline. |

---

## Compilar con Xcode + Finder Sync Extension

Para compilar también la extensión de menú contextual del Finder (`FIFinderSync` con *"Estampar Sticker..."*, *"Aplicar último sticker"*, *"Restaurar ícono original"* y badges dinámicos en carpetas monitoreadas):

```bash
brew install xcodegen
# Desde dentro de FinderStamp/:
xcodegen generate
open FinderStamp.xcodeproj
```

1. Selecciona tu **Development Team** en `FinderStamp`, `FinderStampCore` y `FinderStampFinderSync`.
2. Verifica que el App Group (`group.com.finderstamp.shared`) coincida en [`AppConfig/FinderStamp.entitlements`](AppConfig/FinderStamp.entitlements), [`Extensions/FinderStampFinderSync/FinderStampFinderSync.entitlements`](Extensions/FinderStampFinderSync/FinderStampFinderSync.entitlements) y [`AppGroupConfig.swift`](Sources/FinderStampCore/Storage/AppGroupConfig.swift).
3. Ejecuta el scheme `FinderStamp` y activa la extensión en **Configuración del Sistema → General → Ítems de inicio de sesión y extensiones → Extensiones de Finder**.

---

## Flujo interno de assets y arquitectura

```text
FinderStamp/
├── Package.swift                                  # Paquete Swift 6 (FinderStampCore, FinderStamp, Tests)
├── project.yml                                    # Especificación XcodeGen (App + FinderSync + App Groups)
├── AppConfig/
│   ├── Info.plist                                 # URL Scheme finderstamp://, AppIcon, NSAppleEventsUsageDescription
│   ├── AppIcon.icns                               # Ícono macOS generado desde docs/assets/app-icon.png
│   └── FinderStamp.entitlements                   # App Groups + Apple Events + Hardened Runtime (sin red)
├── Extensions/FinderStampFinderSync/
│   ├── FinderSync.swift                           # FIFinderSync: menú contextual + badges dinámicos
│   ├── Info.plist                                 # Extensión com.apple.FinderSync
│   └── FinderStampFinderSync.entitlements     # App Sandbox + App Groups
├── Scripts/
│   ├── run_app.sh                                 # Empaquetador y lanzador .app en 1 comando
│   ├── cutout_sticker.swift                       # Recorte RGBA sin halo de stickers con fondo negro
│   ├── generate_starter_stickers.swift            # Generador CoreGraphics de stickers vinilo del Pack Starter
│   └── render_readme_demo.swift                   # Renderizador de la comparativa Antes/Después real
├── Sources/
│   ├── FinderStampCore/
│   │   ├── Resources/BundledStickers/             # Pack Starter RGBA offline
│   │   ├── Models/StickerModels.swift             # Modelos Codable y Sendable
│   │   ├── Storage/AppGroupConfig.swift           # App Group compartido + URL scheme + notificaciones
│   │   ├── Storage/StickerLibraryStore.swift      # Persistencia Application Support + resolución de bundle
│   │   ├── Engine/IconCompositor.swift            # QuickLook + CoreGraphics 1024×1024 + CoreText + lotes
│   │   ├── Engine/IconSnapshot.swift              # Copia exacta del ícono previo para Deshacer
│   │   ├── Engine/SVGRasterizer.swift             # Rasterizador SVG -> PNG RGBA transparente (WebKit)
│   │   ├── Finder/FinderTag.swift                 # Etiqueta nativa de Finder de cada estado
│   │   └── Finder/FinderSelectionReader.swift     # Lectura segura de selección en Finder (NSAppleScript)
│   └── FinderStampApp/
│       ├── FinderStampApp.swift                   # MenuBarExtra + AppDelegate + apertura automática + ⌘⇧S
│       ├── Window/FloatingPanelController.swift   # Ventana flotante NSPanel sobre Finder
│       ├── Window/GlobalHotkeyManager.swift       # Carbon RegisterEventHotKey (sin permiso de Accesibilidad)
│       ├── ViewModels/StampStudioViewModel.swift  # @Observable @MainActor (doble clic, Deshacer, selector)
│       └── Views/
│           ├── StampStudioView.swift              # Selector, búsqueda, atajos, drop-to-import y lotes
│           ├── PreviewCardView.swift              # Vista previa en vivo + Drag & Drop + selector manual
│           └── BadgeCreatorSheet.swift            # Creador visual de etiquetas de estado
└── Tests/FinderStampCoreTests/
    └── IconCompositorTests.swift                  # Suite Swift Testing
```

### Añadir stickers generados con Nano Banana 3 al Pack Starter

Para incorporar nuevos stickers generados internamente durante el desarrollo (sin incluir APIs ni llaves en la app):
1. Genera el sticker con borde blanco *die-cut* sobre fondo negro sólido (`#000000`).
2. Extráelo a PNG RGBA transparente sin halo con [`Scripts/cutout_sticker.swift`](Scripts/cutout_sticker.swift):
   ```bash
   swift Scripts/cutout_sticker.swift ruta/al/sticker.jpg Sources/FinderStampCore/Resources/BundledStickers/sticker-nuevo.png 12
   ```
3. Regístralo en `StickerLibraryStore.defaultStickers()` o arrastra el PNG directamente sobre la librería de la app.
