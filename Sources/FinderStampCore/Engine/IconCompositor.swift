import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
@preconcurrency import QuickLookThumbnailing
import UniformTypeIdentifiers

public enum IconCompositorError: LocalizedError, Sendable {
    case fileDoesNotExist(URL)
    case unableToCreateContext
    case unableToRenderFinalImage
    case stickerImageMissing(String)
    case stickerImageDecodeFailed(URL)
    case workspaceSetIconFailed(URL)
    case workspaceRestoreIconFailed(URL)
    case signedBundleNotSupported(URL)

    public var errorDescription: String? {
        switch self {
        case .fileDoesNotExist(let url):
            "El archivo no existe: \(url.lastPathComponent)."
        case .unableToCreateContext:
            "No se pudo inicializar el contexto gráfico de CoreGraphics."
        case .unableToRenderFinalImage:
            "No se pudo generar el CGImage compuesto."
        case .stickerImageMissing(let name):
            "No se encontró el archivo de imagen para el sticker '\(name)'."
        case .stickerImageDecodeFailed(let url):
            "No se pudo decodificar la imagen del sticker: \(url.lastPathComponent)."
        case .workspaceSetIconFailed(let url):
            "macOS no permitió asignar el ícono o la etiqueta a '\(url.lastPathComponent)'. Verifica permisos de escritura."
        case .workspaceRestoreIconFailed(let url):
            "No se pudo restaurar el ícono original de '\(url.lastPathComponent)'."
        case .signedBundleNotSupported(let url):
            "'\(url.lastPathComponent)' es una app firmada: estamparla invalidaría su firma, así que no se modificó."
        }
    }
}

/// Progreso reportado durante operaciones por lote.
public struct BatchProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let currentFileName: String

    public init(completed: Int, total: Int, currentFileName: String) {
        self.completed = completed
        self.total = total
        self.currentFileName = currentFileName
    }

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }
}

/// Motor nativo de composición y estampado de íconos para macOS.
///
/// Combina:
/// 1. `QuickLookThumbnailing` (`QLThumbnailGenerator`) para extraer la miniatura real de videos (`.mp4`, `.mov`, etc.), imágenes y documentos.
/// 2. `AppKit` (`NSWorkspace`) para íconos nativos de carpetas y aplicación/restauración (`setIcon`).
/// 3. `CoreGraphics` + `CoreText` para composición de alta resolución (512×512 o 1024×1024) 100% thread-safe.
public final class IconCompositor: Sendable {
    private let store: StickerLibraryStore

    /// `NSWorkspace.setIcon` invoca internamente `CarbonCore` (`UpdateResFileCommon`), que no es
    /// thread-safe. Serializamos exclusivamente la escritura del ícono manteniendo paralela la
    /// extracción QuickLook y la composición CoreGraphics.
    private static let workspaceIconQueue = DispatchQueue(
        label: "com.finderstamp.workspace-set-icon",
        qos: .userInitiated
    )

    public init(store: StickerLibraryStore = StickerLibraryStore()) {
        self.store = store
    }

    // MARK: - Public Single & Preview API

    /// Genera una imagen compuesta lista para vista previa en SwiftUI o para estampar en Finder.
    public func composePreview(
        for fileURL: URL,
        sticker: StickerItem,
        configuration: StampConfiguration = StampConfiguration()
    ) async throws -> CGImage {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw IconCompositorError.fileDoesNotExist(fileURL)
        }

        let base = try await fetchBaseImage(
            for: fileURL,
            pixelSize: configuration.canvasSize,
            avoidExistingCustomIcon: configuration.cleanExistingIconBeforeRestamp
        )

        let overlay = try resolveOverlayImage(
            for: sticker,
            canvasSize: configuration.canvasSize,
            configuration: configuration
        )

        return try composite(
            baseImage: base.image,
            isContentThumbnail: base.isContentThumbnail,
            overlayImage: overlay,
            isBadgeOverlay: sticker.isBadge,
            configuration: configuration
        )
    }

    /// Genera únicamente la imagen de un sticker o badge (útil para miniaturas en la grilla SwiftUI).
    public func renderStickerThumbnail(
        _ sticker: StickerItem,
        pixelSize: Int = 256
    ) throws -> CGImage {
        switch sticker.kind {
        case .badge(let style):
            return try renderBadgeImage(style: style, targetWidth: CGFloat(pixelSize))
        case .image, .bundledImage:
            guard let url = store.resolvedImageURL(for: sticker) else {
                throw IconCompositorError.stickerImageMissing(sticker.name)
            }
            return try loadCGImage(from: url, maxPixelSize: pixelSize)
        }
    }

    /// Estampa un sticker o etiqueta directamente sobre el archivo o carpeta en el Finder.
    public func stamp(
        fileURL: URL,
        with sticker: StickerItem,
        configuration: StampConfiguration = StampConfiguration()
    ) async throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw IconCompositorError.fileDoesNotExist(fileURL)
        }
        guard !Self.isSignedBundle(fileURL) else {
            throw IconCompositorError.signedBundleNotSupported(fileURL)
        }

        let composedCGImage = try await composePreview(
            for: fileURL,
            sticker: sticker,
            configuration: configuration
        )

        guard await Self.applyWorkspaceIconAsync(
            composedCGImage,
            to: fileURL,
            tag: configuration.addFinderTag ? sticker.finderTag : nil,
            clearFirst: configuration.cleanExistingIconBeforeRestamp
        ) != nil else {
            throw IconCompositorError.workspaceSetIconFailed(fileURL)
        }

        // Actualiza el mapa de badges dinámicos compartido con la Finder Sync Extension (si aplica).
        if let badgeID = sticker.finderSyncBadgeID {
            store.setDynamicBadge(badgeID, for: [fileURL])
            notifyFinderSyncBadgesChanged()
        }
    }

    /// Restaura el ícono o miniatura original generada por macOS (`setIcon(nil, forFile: ...)`).
    public func restoreOriginalIcon(for fileURL: URL) throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw IconCompositorError.fileDoesNotExist(fileURL)
        }

        let cleared = Self.clearWorkspaceIconSync(for: fileURL)
        guard cleared else {
            throw IconCompositorError.workspaceRestoreIconFailed(fileURL)
        }

        store.setDynamicBadge(nil, for: [fileURL])
        notifyFinderSyncBadgesChanged()
    }

    // MARK: - Async Batch Processing (Bounded Concurrency)

    /// Estampa un lote de archivos/carpetas en paralelo usando `TaskGroup` con concurrencia acotada.
    /// Ideal para 10, 50 o más videos sin bloquear la interfaz ni disparar picos de memoria.
    public func stampBatch(
        fileURLs: [URL],
        with sticker: StickerItem,
        configuration: StampConfiguration = StampConfiguration(),
        maxConcurrency: Int = 6,
        onProgress: (@Sendable (BatchProgress) -> Void)? = nil
    ) async -> BatchStampSummary {
        let start = Date()
        guard !fileURLs.isEmpty else {
            return BatchStampSummary(results: [], duration: 0)
        }

        // Pre-renderizamos el overlay UNA SOLA VEZ para todo el lote.
        let preRenderedOverlay: CGImage
        do {
            preRenderedOverlay = try resolveOverlayImage(
                for: sticker,
                canvasSize: configuration.canvasSize,
                configuration: configuration
            )
        } catch {
            let failures = fileURLs.map {
                StampFileResult(url: $0, succeeded: false, errorDescription: error.localizedDescription)
            }
            return BatchStampSummary(results: failures, duration: Date().timeIntervalSince(start))
        }

        let concurrency = max(1, min(maxConcurrency, fileURLs.count))
        let previousBadges = store.loadDynamicBadges()
        var resultsByIndex = Array<StampFileResult?>(repeating: nil, count: fileURLs.count)
        var completedCount = 0

        await withTaskGroup(of: (Int, StampFileResult).self) { group in
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < fileURLs.count else { return }
                let index = nextIndex
                let url = fileURLs[index]
                nextIndex += 1

                group.addTask { [self] in
                    let result = await self.stampSingleWithPreRenderedOverlay(
                        fileURL: url,
                        overlay: preRenderedOverlay,
                        isBadgeOverlay: sticker.isBadge,
                        finderTag: configuration.addFinderTag ? sticker.finderTag : nil,
                        previousBadgeID: previousBadges[url.standardizedFileURL.path],
                        configuration: configuration
                    )
                    return (index, result)
                }
            }

            for _ in 0..<concurrency {
                enqueueNext()
            }

            while let (index, result) = await group.next() {
                resultsByIndex[index] = result
                completedCount += 1
                onProgress?(
                    BatchProgress(
                        completed: completedCount,
                        total: fileURLs.count,
                        currentFileName: result.url.lastPathComponent
                    )
                )
                enqueueNext()
            }
        }

        if let badgeID = sticker.finderSyncBadgeID {
            let succeededURLs = resultsByIndex.compactMap { $0?.succeeded == true ? $0?.url : nil }
            store.setDynamicBadge(badgeID, for: succeededURLs)
            notifyFinderSyncBadgesChanged()
        }

        let orderedResults = resultsByIndex.compactMap { $0 }
        return BatchStampSummary(
            results: orderedResults,
            duration: Date().timeIntervalSince(start)
        )
    }

    /// Restaura en lote los íconos originales de todos los archivos/carpetas indicados.
    public func restoreBatch(
        fileURLs: [URL],
        maxConcurrency: Int = 6,
        onProgress: (@Sendable (BatchProgress) -> Void)? = nil
    ) async -> BatchStampSummary {
        let start = Date()
        guard !fileURLs.isEmpty else {
            return BatchStampSummary(results: [], duration: 0)
        }

        let concurrency = max(1, min(maxConcurrency, fileURLs.count))
        let previousBadges = store.loadDynamicBadges()
        var resultsByIndex = Array<StampFileResult?>(repeating: nil, count: fileURLs.count)
        var completedCount = 0

        await withTaskGroup(of: (Int, StampFileResult).self) { group in
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < fileURLs.count else { return }
                let index = nextIndex
                let url = fileURLs[index]
                nextIndex += 1

                group.addTask {
                    do {
                        guard var previous = await Self.applyWorkspaceIconAsync(nil, to: url) else {
                            throw IconCompositorError.workspaceRestoreIconFailed(url)
                        }
                        previous.previousBadgeID = previousBadges[url.standardizedFileURL.path]
                        return (index, StampFileResult(url: url, succeeded: true, previousIcon: previous))
                    } catch {
                        return (
                            index,
                            StampFileResult(
                                url: url,
                                succeeded: false,
                                errorDescription: error.localizedDescription
                            )
                        )
                    }
                }
            }

            for _ in 0..<concurrency {
                enqueueNext()
            }

            while let (index, result) = await group.next() {
                resultsByIndex[index] = result
                completedCount += 1
                onProgress?(
                    BatchProgress(
                        completed: completedCount,
                        total: fileURLs.count,
                        currentFileName: result.url.lastPathComponent
                    )
                )
                enqueueNext()
            }
        }

        let succeededURLs = resultsByIndex.compactMap { $0?.succeeded == true ? $0?.url : nil }
        store.setDynamicBadge(nil, for: succeededURLs)
        notifyFinderSyncBadgesChanged()

        return BatchStampSummary(
            results: resultsByIndex.compactMap { $0 },
            duration: Date().timeIntervalSince(start)
        )
    }

    /// Revierte una operación anterior devolviendo a cada elemento el ícono y badge exactos que tenía.
    public func undoBatch(
        _ snapshots: [IconSnapshot],
        onProgress: (@Sendable (BatchProgress) -> Void)? = nil
    ) async -> BatchStampSummary {
        let start = Date()
        var results: [StampFileResult] = []

        for snapshot in snapshots {
            let url = snapshot.url
            let restored = await withCheckedContinuation { continuation in
                Self.workspaceIconQueue.async { continuation.resume(returning: snapshot.restore()) }
            }
            if restored {
                store.setDynamicBadge(snapshot.previousBadgeID, for: [url])
            }
            let error: IconCompositorError? = if restored {
                nil
            } else if FileManager.default.fileExists(atPath: url.path) {
                .workspaceRestoreIconFailed(url)
            } else {
                .fileDoesNotExist(url)
            }
            results.append(
                StampFileResult(url: url, succeeded: restored, errorDescription: error?.localizedDescription)
            )
            onProgress?(
                BatchProgress(completed: results.count, total: snapshots.count, currentFileName: url.lastPathComponent)
            )
        }

        notifyFinderSyncBadgesChanged()
        return BatchStampSummary(results: results, duration: Date().timeIntervalSince(start))
    }

    // MARK: - CoreGraphics Compositing Engine (Testable & Pure)

    /// Compone la imagen base + overlay (sticker o badge) en un lienzo cuadrado de alta resolución
    /// preservando proporciones exactas de ambos elementos.
    public func composite(
        baseImage: CGImage,
        isContentThumbnail: Bool,
        overlayImage: CGImage,
        isBadgeOverlay: Bool,
        configuration: StampConfiguration
    ) throws -> CGImage {
        let size = max(256, min(configuration.canvasSize, 1024))
        let canvasSide = CGFloat(size)
        let canvasRect = CGRect(x: 0, y: 0, width: canvasSide, height: canvasSide)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw IconCompositorError.unableToCreateContext
        }

        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.clear(canvasRect)

        // 1. Calcular el rectángulo del contenido base preservando aspect ratio (16:9, 9:16, 1:1, etc.).
        // Reservamos un ligero margen exterior en miniaturas de video/foto para que la sombra y el
        // redondeo no se corten contra el borde del lienzo del ícono.
        let baseMargin = isContentThumbnail ? canvasSide * 0.045 : canvasSide * 0.02
        let availableBaseRect = canvasRect.insetBy(dx: baseMargin, dy: baseMargin)
        let baseDrawRect = Self.aspectFitRect(
            contentSize: CGSize(width: baseImage.width, height: baseImage.height),
            in: availableBaseRect
        )

        // 2. Dibujar la imagen base (con esquinas redondeadas + sombra sutil si es miniatura de contenido).
        if isContentThumbnail && configuration.roundedThumbnailCorners {
            let cornerRadius = min(baseDrawRect.width, baseDrawRect.height) * 0.075
            let roundedPath = CGPath(
                roundedRect: baseDrawRect,
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )

            // Sombra sutil bajo la miniatura para contraste en Finder Light & Dark Mode
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -canvasSide * 0.012),
                blur: canvasSide * 0.025,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.32)
            )
            ctx.addPath(roundedPath)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()

            // Clip + imagen real
            ctx.saveGState()
            ctx.addPath(roundedPath)
            ctx.clip()
            ctx.draw(baseImage, in: baseDrawRect)
            ctx.restoreGState()

            // Borde sutil estilo macOS (hairline translúcido)
            ctx.saveGState()
            ctx.addPath(roundedPath)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
            ctx.setLineWidth(max(1.5, canvasSide * 0.003))
            ctx.strokePath()
            ctx.restoreGState()
        } else {
            ctx.draw(baseImage, in: baseDrawRect)
        }

        // 3. Calcular el rectángulo del sticker/badge anclado a `baseDrawRect` (no al vacío alrededor de videos 16:9 / 9:16).
        let clampedScale = CGFloat(max(0.18, min(configuration.relativeScale, 0.82)))
        let clampedInset = CGFloat(max(0.0, min(configuration.edgeInsetRatio, 0.16)))

        let anchorReferenceSide = max(baseDrawRect.width, baseDrawRect.height)
        let maxOverlayWidth: CGFloat
        let maxOverlayHeight: CGFloat

        if isBadgeOverlay {
            // Los badges tipo cápsula son más anchos que altos; escalamos respecto al ancho del contenido.
            maxOverlayWidth = min(baseDrawRect.width * 0.92, anchorReferenceSide * clampedScale * 1.45)
            maxOverlayHeight = anchorReferenceSide * clampedScale * 0.56
        } else {
            let boxSide = anchorReferenceSide * clampedScale
            maxOverlayWidth = min(baseDrawRect.width * 0.88, boxSide)
            maxOverlayHeight = min(baseDrawRect.height * 0.88, boxSide)
        }

        let overlaySize = Self.aspectFitSize(
            contentSize: CGSize(width: overlayImage.width, height: overlayImage.height),
            maxSize: CGSize(width: maxOverlayWidth, height: maxOverlayHeight)
        )

        let inset = min(baseDrawRect.width, baseDrawRect.height) * clampedInset
        let overlayRect = Self.anchoredRect(
            size: overlaySize,
            in: baseDrawRect,
            corner: configuration.corner,
            inset: inset
        )

        let clampedOffsetX = CGFloat(max(-0.45, min(configuration.offsetX, 0.45)))
        let clampedOffsetY = CGFloat(max(-0.45, min(configuration.offsetY, 0.45)))
        let offsetRect = overlayRect.offsetBy(
            dx: clampedOffsetX * baseDrawRect.width,
            dy: -clampedOffsetY * baseDrawRect.height
        )

        // 4. Dibujar el sticker o badge con sombra natural y rotación opcional.
        ctx.saveGState()
        if configuration.dropShadowEnabled {
            ctx.setShadow(
                offset: CGSize(width: 0, height: -canvasSide * 0.010),
                blur: canvasSide * 0.022,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45)
            )
        }
        let clampedDegrees = max(-45.0, min(configuration.rotationDegrees, 45.0))
        if abs(clampedDegrees) > 0.05 {
            ctx.translateBy(x: offsetRect.midX, y: offsetRect.midY)
            ctx.rotate(by: -CGFloat(clampedDegrees) * .pi / 180.0)
            let centeredRect = CGRect(
                x: -offsetRect.width / 2.0,
                y: -offsetRect.height / 2.0,
                width: offsetRect.width,
                height: offsetRect.height
            )
            ctx.draw(overlayImage, in: centeredRect)
        } else {
            ctx.draw(overlayImage, in: offsetRect)
        }
        ctx.restoreGState()

        guard let finalImage = ctx.makeImage() else {
            throw IconCompositorError.unableToRenderFinalImage
        }
        return finalImage
    }

    // MARK: - High-DPI Status Badge Renderer (CoreGraphics + CoreText)

    /// Renderiza un badge visual limpio tipo cápsula (texto + color) en alta resolución sin depender del hilo principal.
    public func renderBadgeImage(
        style: BadgeStyle,
        targetWidth: CGFloat = 640
    ) throws -> CGImage {
        let displayText = style.uppercase
            ? style.text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            : style.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeText = displayText.isEmpty ? "TAG" : displayText

        let width = max(200, Int(ceil(targetWidth)))
        let height = max(92, Int(ceil(CGFloat(width) * 0.34)))
        let rect = CGRect(x: 0, y: 0, width: width, height: height)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw IconCompositorError.unableToCreateContext
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)
        ctx.clear(rect)

        let borderWidth = max(4.0, CGFloat(height) * 0.045)
        let pillRect = rect.insetBy(dx: borderWidth, dy: borderWidth)
        let cornerRadius = pillRect.height * 0.48
        let pillPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )

        // Fondo sólido vibrante del badge
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(style.backgroundColor.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Sutil brillo superior para acabado tipo macOS
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.clip()
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(red: 1, green: 1, blue: 1, alpha: 0.24),
                CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
            ] as CFArray,
            locations: [0.0, 0.55]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: pillRect.midX, y: pillRect.maxY),
                end: CGPoint(x: pillRect.midX, y: pillRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // Borde exterior de contraste (ayuda a leer sobre videos oscuros y claros)
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setStrokeColor(style.borderColor.cgColor)
        ctx.setLineWidth(borderWidth)
        ctx.strokePath()
        ctx.restoreGState()

        // Texto auto-escalado con CoreText
        let horizontalPadding = pillRect.width * 0.12
        let maxTextWidth = pillRect.width - horizontalPadding * 2
        let initialFontSize = pillRect.height * 0.54

        let (line, bounds) = makeFittedTextLine(
            text: safeText,
            maxWidth: maxTextWidth,
            initialFontSize: initialFontSize,
            textColor: style.textColor.cgColor
        )

        let textX = pillRect.midX - bounds.width / 2.0 - bounds.origin.x
        let textY = pillRect.midY - bounds.height / 2.0 - bounds.origin.y

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: textX, y: textY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        guard let image = ctx.makeImage() else {
            throw IconCompositorError.unableToRenderFinalImage
        }
        return image
    }

    // MARK: - Thumbnail & Icon Extraction

    private struct BaseImagePayload: Sendable {
        let image: CGImage
        let isContentThumbnail: Bool
    }

    /// Obtiene la miniatura real (videos `.mp4`/`.mov`, fotos, PDFs) vía `QLThumbnailGenerator`,
    /// o el ícono nativo del sistema vía `NSWorkspace` para carpetas y archivos sin thumbnail.
    private func fetchBaseImage(
        for fileURL: URL,
        pixelSize: Int,
        avoidExistingCustomIcon: Bool
    ) async throws -> BaseImagePayload {
        let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey])
        let isDirectory = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)

        // 1. Para archivos (especialmente videos): solicitar exclusivamente `.thumbnail` a QuickLook
        // para obtener el fotograma real del video e ignorar cualquier ícono personalizado anterior.
        if !isDirectory {
            let request = QLThumbnailGenerator.Request(
                fileAt: fileURL,
                size: CGSize(width: pixelSize, height: pixelSize),
                scale: 1.0,
                representationTypes: .thumbnail
            )

            if let thumbnailCGImage = try? await generateQuickLookCGImage(for: request) {
                return BaseImagePayload(image: thumbnailCGImage, isContentThumbnail: true)
            }
        }

        // 2. Fallback para carpetas o archivos sin proveedor de miniatura QuickLook.
        let nsIcon: NSImage
        if isDirectory {
            let hasCustomFolderIcon = FileManager.default.fileExists(
                atPath: fileURL.appendingPathComponent("Icon\r").path
            )
            if avoidExistingCustomIcon && hasCustomFolderIcon {
                // Evita leer una carpeta que ya tiene un sticker estampado encima.
                nsIcon = NSWorkspace.shared.icon(for: .folder)
            } else {
                nsIcon = NSWorkspace.shared.icon(forFile: fileURL.path)
            }
        } else if avoidExistingCustomIcon, let contentType = values?.contentType {
            nsIcon = NSWorkspace.shared.icon(for: contentType)
        } else {
            nsIcon = NSWorkspace.shared.icon(forFile: fileURL.path)
        }

        let cgImage = try rasterizeNSImage(nsIcon, pixelSize: pixelSize)
        return BaseImagePayload(image: cgImage, isContentThumbnail: false)
    }

    private func generateQuickLookCGImage(
        for request: QLThumbnailGenerator.Request
    ) async throws -> CGImage {
        let representation = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        return representation.cgImage
    }

    // MARK: - Private Helpers

    private func stampSingleWithPreRenderedOverlay(
        fileURL: URL,
        overlay: CGImage,
        isBadgeOverlay: Bool,
        finderTag: FinderTag?,
        previousBadgeID: String?,
        configuration: StampConfiguration
    ) async -> StampFileResult {
        do {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                throw IconCompositorError.fileDoesNotExist(fileURL)
            }
            guard !Self.isSignedBundle(fileURL) else {
                throw IconCompositorError.signedBundleNotSupported(fileURL)
            }

            let base = try await fetchBaseImage(
                for: fileURL,
                pixelSize: configuration.canvasSize,
                avoidExistingCustomIcon: configuration.cleanExistingIconBeforeRestamp
            )

            let composed = try composite(
                baseImage: base.image,
                isContentThumbnail: base.isContentThumbnail,
                overlayImage: overlay,
                isBadgeOverlay: isBadgeOverlay,
                configuration: configuration
            )

            guard var previous = await Self.applyWorkspaceIconAsync(
                composed,
                to: fileURL,
                tag: finderTag,
                clearFirst: configuration.cleanExistingIconBeforeRestamp
            ) else {
                throw IconCompositorError.workspaceSetIconFailed(fileURL)
            }
            previous.previousBadgeID = previousBadgeID

            return StampFileResult(url: fileURL, succeeded: true, previousIcon: previous)
        } catch {
            return StampFileResult(
                url: fileURL,
                succeeded: false,
                errorDescription: error.localizedDescription
            )
        }
    }

    private func resolveOverlayImage(
        for sticker: StickerItem,
        canvasSize: Int,
        configuration: StampConfiguration
    ) throws -> CGImage {
        switch sticker.kind {
        case .badge(let style):
            let badgeWidth = CGFloat(canvasSize) * max(0.45, CGFloat(configuration.relativeScale) * 1.4)
            return try renderBadgeImage(style: style, targetWidth: badgeWidth)
        case .image, .bundledImage:
            guard let url = store.resolvedImageURL(for: sticker) else {
                throw IconCompositorError.stickerImageMissing(sticker.name)
            }
            return try loadCGImage(from: url, maxPixelSize: canvasSize)
        }
    }

    private func loadCGImage(from url: URL, maxPixelSize: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw IconCompositorError.stickerImageDecodeFailed(url)
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return thumbnail
        }
        if let full = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return full
        }
        throw IconCompositorError.stickerImageDecodeFailed(url)
    }

    private func rasterizeNSImage(_ nsImage: NSImage, pixelSize: Int) throws -> CGImage {
        let targetSize = NSSize(width: pixelSize, height: pixelSize)
        var proposedRect = NSRect(origin: .zero, size: targetSize)

        if let direct = nsImage.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil),
           direct.width >= pixelSize / 2 {
            return direct
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw IconCompositorError.unableToCreateContext
        }

        ctx.interpolationQuality = .high
        let graphicsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        nsImage.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = ctx.makeImage() else {
            throw IconCompositorError.unableToRenderFinalImage
        }
        return cgImage
    }

    /// Indica si es un bundle firmado (`.app`, `.framework`...). Añadirle un ícono invalida su firma.
    /// Los paquetes de documentos (`.fcpbundle`, `.photoslibrary`) no van firmados y sí se pueden estampar.
    static func isSignedBundle(_ url: URL) -> Bool {
        ["Contents/_CodeSignature", "_CodeSignature", "Versions/Current/_CodeSignature"].contains {
            FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path)
        }
    }

    /// Aplica o limpia el ícono personalizado de Finder serializando acceso al Resource Manager de `CarbonCore`.
    /// Devuelve el estado anterior para poder deshacer, o `nil` si falló (dejando el ícono previo intacto).
    private static func applyWorkspaceIconAsync(
        _ cgImage: CGImage?,
        to url: URL,
        tag: FinderTag? = nil,
        clearFirst: Bool = false
    ) async -> IconSnapshot? {
        await withCheckedContinuation { continuation in
            workspaceIconQueue.async {
                guard let previous = try? IconSnapshot.capture(for: url) else {
                    continuation.resume(returning: nil)
                    return
                }
                let path = url.path
                if clearFirst && cgImage != nil {
                    _ = NSWorkspace.shared.setIcon(nil, forFile: path, options: [])
                }
                let iconImage = cgImage.map { Self.makeRetinaNSImage(from: $0) }
                let ok = NSWorkspace.shared.setIcon(iconImage, forFile: path, options: [])
                    && applyStatusTag(tag, to: url)
                if !ok { _ = previous.restore() }
                continuation.resume(returning: ok ? previous : nil)
            }
        }
    }

    private static func clearWorkspaceIconSync(for url: URL) -> Bool {
        workspaceIconQueue.sync {
            NSWorkspace.shared.setIcon(nil, forFile: url.path, options: []) && applyStatusTag(nil, to: url)
        }
    }

    private static func applyStatusTag(_ tag: FinderTag?, to url: URL) -> Bool {
        do {
            try FinderStatusTag.apply(tag, to: url)
            return true
        } catch {
            NSLog("FinderStamp: no se pudo etiquetar %@: %@", url.lastPathComponent, error.localizedDescription)
            return false
        }
    }

    /// Crea un `NSImage` Retina-ready (representación de píxeles completa de 1024×1024 sobre tamaño lógico 512×512).
    private static func makeRetinaNSImage(from cgImage: CGImage) -> NSImage {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let logicalSide = CGFloat(cgImage.width) / 2.0
        let image = NSImage(size: NSSize(width: logicalSide, height: logicalSide))
        image.addRepresentation(rep)
        return image
    }

    private func makeFittedTextLine(
        text: String,
        maxWidth: CGFloat,
        initialFontSize: CGFloat,
        textColor: CGColor
    ) -> (CTLine, CGRect) {
        var fontSize = initialFontSize
        let minFontSize = max(14.0, initialFontSize * 0.32)

        while true {
            let nsFont = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
            let roundedDescriptor = nsFont.fontDescriptor.withDesign(.rounded) ?? nsFont.fontDescriptor
            let finalFont = NSFont(descriptor: roundedDescriptor, size: fontSize) ?? nsFont

            let attributes: [NSAttributedString.Key: Any] = [
                .font: finalFont,
                .foregroundColor: NSColor(cgColor: textColor) ?? NSColor.white,
                .kern: fontSize * 0.04
            ]
            let attributed = NSAttributedString(string: text, attributes: attributes)
            let line = CTLineCreateWithAttributedString(attributed)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

            if bounds.width <= maxWidth || fontSize <= minFontSize {
                return (line, bounds)
            }
            let ratio = maxWidth / max(bounds.width, 1)
            fontSize = max(minFontSize, floor(fontSize * min(ratio, 0.92)))
        }
    }

    private func notifyFinderSyncBadgesChanged() {
        DistributedNotificationCenter.default().postNotificationName(
            AppGroupConfig.badgesDidChangeNotificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    // MARK: - Geometry Utilities (Internal for Unit Tests)

    static func aspectFitRect(contentSize: CGSize, in container: CGRect) -> CGRect {
        let fitted = aspectFitSize(contentSize: contentSize, maxSize: container.size)
        return CGRect(
            x: container.midX - fitted.width / 2.0,
            y: container.midY - fitted.height / 2.0,
            width: fitted.width,
            height: fitted.height
        )
    }

    static func aspectFitSize(contentSize: CGSize, maxSize: CGSize) -> CGSize {
        guard contentSize.width > 0, contentSize.height > 0,
              maxSize.width > 0, maxSize.height > 0 else {
            return maxSize
        }
        let widthRatio = maxSize.width / contentSize.width
        let heightRatio = maxSize.height / contentSize.height
        let scale = min(widthRatio, heightRatio)
        return CGSize(
            width: contentSize.width * scale,
            height: contentSize.height * scale
        )
    }

    /// Calcula el rectángulo anclado en coordenadas CoreGraphics (origen inferior-izquierdo).
    static func anchoredRect(
        size: CGSize,
        in bounds: CGRect,
        corner: StampCorner,
        inset: CGFloat
    ) -> CGRect {
        let x: CGFloat
        let y: CGFloat

        switch corner {
        case .bottomRight:
            x = bounds.maxX - size.width - inset
            y = bounds.minY + inset
        case .bottomCenter:
            x = bounds.midX - size.width / 2.0
            y = bounds.minY + inset
        case .bottomLeft:
            x = bounds.minX + inset
            y = bounds.minY + inset
        case .topRight:
            x = bounds.maxX - size.width - inset
            y = bounds.maxY - size.height - inset
        case .topCenter:
            x = bounds.midX - size.width / 2.0
            y = bounds.maxY - size.height - inset
        case .topLeft:
            x = bounds.minX + inset
            y = bounds.maxY - size.height - inset
        case .center:
            x = bounds.midX - size.width / 2.0
            y = bounds.midY - size.height / 2.0
        }

        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}
