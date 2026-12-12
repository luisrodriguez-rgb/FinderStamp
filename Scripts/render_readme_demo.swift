#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Genera `docs/assets/before-after-demo.png` (1600×820) comparando una ventana
/// estándar del Finder ("ANTES") frente a los mismos archivos estampados con los
/// stickers reales del Pack Starter usando las reglas de composición de `IconCompositor`.
///
/// Uso (desde la raíz `FinderStamp/`):
///   swift Scripts/render_readme_demo.swift
let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let stickersDir = cwd.appendingPathComponent("Sources/FinderStampCore/Resources/BundledStickers", isDirectory: true)
let outputURL = cwd.appendingPathComponent("docs/assets/before-after-demo.png")
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

// MARK: - Helpers

func makeContext(width: Int, height: Int) -> CGContext {
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("No se pudo crear CGContext")
    }
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    return ctx
}

func loadPNG(_ url: URL) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        fatalError("No se pudo cargar PNG: \(url.path)")
    }
    return img
}

func aspectFitRect(contentSize: CGSize, in container: CGRect) -> CGRect {
    let scale = min(container.width / contentSize.width, container.height / contentSize.height)
    let w = contentSize.width * scale
    let h = contentSize.height * scale
    return CGRect(x: container.midX - w / 2, y: container.midY - h / 2, width: w, height: h)
}

func drawText(
    _ text: String,
    in ctx: CGContext,
    centerX: CGFloat? = nil,
    x: CGFloat? = nil,
    y: CGFloat,
    fontSize: CGFloat,
    weight: NSFont.Weight = .medium,
    color: NSColor = .white,
    rounded: Bool = false
) {
    let baseFont = NSFont.systemFont(ofSize: fontSize, weight: weight)
    let finalFont: NSFont
    if rounded, let desc = baseFont.fontDescriptor.withDesign(.rounded) {
        finalFont = NSFont(descriptor: desc, size: fontSize) ?? baseFont
    } else {
        finalFont = baseFont
    }

    let attr = NSAttributedString(
        string: text,
        attributes: [.font: finalFont, .foregroundColor: color]
    )
    let line = CTLineCreateWithAttributedString(attr)
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let drawX = centerX.map { $0 - bounds.width / 2 - bounds.origin.x } ?? ((x ?? 0) - bounds.origin.x)
    let drawY = y - bounds.height / 2 - bounds.origin.y

    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: drawX, y: drawY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

// MARK: - Synthetic 16:9 Video Thumbnails & Folder Icon

func makeVideoScene1() -> CGImage {
    // Escena 1: Estudio Neón (magenta + cyan + silueta cámara/creador)
    let w = 960, h = 540
    let c = makeContext(width: w, height: h)
    let rect = CGRect(x: 0, y: 0, width: w, height: h)

    if let grad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.08, green: 0.06, blue: 0.18, alpha: 1),
            CGColor(red: 0.22, green: 0.08, blue: 0.34, alpha: 1),
            CGColor(red: 0.05, green: 0.22, blue: 0.35, alpha: 1)
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        c.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
    }

    // Luces de neón bokeh
    let glows: [(CGFloat, CGFloat, CGFloat, CGColor)] = [
        (230, 380, 220, CGColor(red: 0.95, green: 0.20, blue: 0.58, alpha: 0.52)),
        (730, 180, 240, CGColor(red: 0.12, green: 0.82, blue: 0.96, alpha: 0.45)),
        (480, 290, 170, CGColor(red: 0.55, green: 0.30, blue: 0.98, alpha: 0.35))
    ]
    for (gx, gy, r, col) in glows {
        if let rad = CGGradient(colorsSpace: colorSpace, colors: [col, CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray, locations: [0, 1]) {
            c.drawRadialGradient(rad, startCenter: CGPoint(x: gx, y: gy), startRadius: 0, endCenter: CGPoint(x: gx, y: gy), endRadius: r, options: [])
        }
    }

    // Tarjeta / aro de luz del estudio
    c.setStrokeColor(CGColor(red: 0.15, green: 0.90, blue: 1.0, alpha: 0.78))
    c.setLineWidth(14)
    c.strokeEllipse(in: CGRect(x: 365, y: 155, width: 230, height: 230))

    // Mesa / silueta inferior
    c.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.10, alpha: 0.88))
    c.fill(CGRect(x: 0, y: 0, width: w, height: 115))

    // Micrófono / sujeto estilizado en centro
    let personHead = CGRect(x: 438, y: 238, width: 84, height: 96)
    c.setFillColor(CGColor(red: 0.12, green: 0.10, blue: 0.18, alpha: 0.96))
    c.fillEllipse(in: personHead)
    let shoulders = CGPath(roundedRect: CGRect(x: 375, y: 95, width: 210, height: 150), cornerWidth: 70, cornerHeight: 70, transform: nil)
    c.addPath(shoulders)
    c.fillPath()

    // Indicador sutil REC
    c.setFillColor(CGColor(red: 0.95, green: 0.22, blue: 0.24, alpha: 0.95))
    c.fillEllipse(in: CGRect(x: 42, y: h - 66, width: 20, height: 20))
    drawText("4K 60FPS", in: c, x: 74, y: CGFloat(h - 56), fontSize: 22, weight: .bold, color: .white.withAlphaComponent(0.82))
    _ = rect
    return c.makeImage()!
}

func makeVideoScene2() -> CGImage {
    // Escena 2: Atardecer dorado sobre horizonte costero
    let w = 960, h = 540
    let c = makeContext(width: w, height: h)

    if let sky = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.16, green: 0.15, blue: 0.36, alpha: 1),
            CGColor(red: 0.72, green: 0.28, blue: 0.36, alpha: 1),
            CGColor(red: 0.99, green: 0.65, blue: 0.25, alpha: 1)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    ) {
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 170), options: [])
    }

    // Sol
    if let sunGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 0.94, blue: 0.68, alpha: 0.95),
            CGColor(red: 1.0, green: 0.55, blue: 0.20, alpha: 0.0)
        ] as CFArray,
        locations: [0.18, 1.0]
    ) {
        c.drawRadialGradient(sunGlow, startCenter: CGPoint(x: 520, y: 245), startRadius: 10, endCenter: CGPoint(x: 520, y: 245), endRadius: 210, options: [])
    }

    // Mar
    if let sea = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.12, green: 0.22, blue: 0.36, alpha: 1),
            CGColor(red: 0.05, green: 0.10, blue: 0.18, alpha: 1)
        ] as CFArray,
        locations: [0, 1]
    ) {
        c.saveGState()
        c.clip(to: CGRect(x: 0, y: 0, width: w, height: 195))
        c.drawLinearGradient(sea, start: CGPoint(x: 0, y: 195), end: CGPoint(x: 0, y: 0), options: [])
        c.restoreGState()
    }

    // Reflejo en el agua
    c.setFillColor(CGColor(red: 1.0, green: 0.75, blue: 0.35, alpha: 0.42))
    for i in 0..<7 {
        let barW = CGFloat(140 - i * 16)
        c.fill(CGRect(x: 520 - barW / 2, y: CGFloat(175 - i * 22), width: barW, height: 7))
    }

    // Silueta de montaña lateral
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: 195))
    path.addLine(to: CGPoint(x: 0, y: 310))
    path.addLine(to: CGPoint(x: 190, y: 255))
    path.addLine(to: CGPoint(x: 340, y: 195))
    path.closeSubpath()
    c.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.14, alpha: 0.92))
    c.addPath(path)
    c.fillPath()

    return c.makeImage()!
}

func makeVideoScene3() -> CGImage {
    // Escena 3: Lente cinematográfico + timeline oscuro B-Roll
    let w = 960, h = 540
    let c = makeContext(width: w, height: h)

    if let bg = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.05, green: 0.11, blue: 0.15, alpha: 1),
            CGColor(red: 0.10, green: 0.24, blue: 0.28, alpha: 1),
            CGColor(red: 0.06, green: 0.09, blue: 0.14, alpha: 1)
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    ) {
        c.drawLinearGradient(bg, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
    }

    // Óptica de cámara
    let center = CGPoint(x: 480, y: 280)
    let rings: [(CGFloat, CGColor)] = [
        (175, CGColor(red: 0.16, green: 0.20, blue: 0.26, alpha: 1)),
        (145, CGColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1)),
        (110, CGColor(red: 0.08, green: 0.34, blue: 0.44, alpha: 0.92)),
        (68,  CGColor(red: 0.03, green: 0.06, blue: 0.12, alpha: 1))
    ]
    for (radius, color) in rings {
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    // Destello en lente
    c.setFillColor(CGColor(red: 0.45, green: 0.92, blue: 1.0, alpha: 0.52))
    c.fillEllipse(in: CGRect(x: 425, y: 310, width: 44, height: 28))

    // Waveform de audio abajo
    c.setFillColor(CGColor(red: 0.22, green: 0.85, blue: 0.72, alpha: 0.65))
    for i in 0..<32 {
        let bh = CGFloat(14 + ((i * 37) % 44))
        c.fill(CGRect(x: 80 + CGFloat(i) * 25, y: 36, width: 12, height: bh))
    }
    return c.makeImage()!
}

func makeFolderCGImage(pixelSize: Int = 512) -> CGImage {
    let nsIcon = NSWorkspace.shared.icon(for: .folder)
    let ctx = makeContext(width: pixelSize, height: pixelSize)
    let g = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = g
    nsIcon.draw(
        in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

// MARK: - Composite Like IconCompositor

func makeFinderTile(
    baseImage: CGImage,
    isContentThumbnail: Bool,
    overlayImage: CGImage?
) -> CGImage {
    let size = 512
    let side = CGFloat(size)
    let ctx = makeContext(width: size, height: size)
    let canvasRect = CGRect(x: 0, y: 0, width: side, height: side)
    ctx.clear(canvasRect)

    let baseMargin = isContentThumbnail ? side * 0.045 : side * 0.02
    let available = canvasRect.insetBy(dx: baseMargin, dy: baseMargin)
    let baseRect = aspectFitRect(contentSize: CGSize(width: baseImage.width, height: baseImage.height), in: available)

    if isContentThumbnail {
        let cr = min(baseRect.width, baseRect.height) * 0.075
        let path = CGPath(roundedRect: baseRect, cornerWidth: cr, cornerHeight: cr, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.012), blur: side * 0.025, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.40))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(baseImage, in: baseRect)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
        ctx.setLineWidth(2.0)
        ctx.strokePath()
        ctx.restoreGState()
    } else {
        ctx.draw(baseImage, in: baseRect)
    }

    if let overlay = overlayImage {
        let anchorSide = max(baseRect.width, baseRect.height)
        let scale: CGFloat = 0.56
        let maxW = min(baseRect.width * 0.90, anchorSide * scale * 1.15)
        let maxH = min(baseRect.height * 0.85, anchorSide * scale)
        let ratio = min(maxW / CGFloat(overlay.width), maxH / CGFloat(overlay.height))
        let ow = CGFloat(overlay.width) * ratio
        let oh = CGFloat(overlay.height) * ratio
        let inset = min(baseRect.width, baseRect.height) * 0.045
        let overlayRect = CGRect(
            x: baseRect.maxX - ow - inset,
            y: baseRect.minY + inset,
            width: ow,
            height: oh
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.010), blur: side * 0.022, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.50))
        ctx.draw(overlay, in: overlayRect)
        ctx.restoreGState()
    }

    return ctx.makeImage()!
}

// MARK: - Build Canvas (1600×820)

let W = 1600
let H = 820
let root = makeContext(width: W, height: H)

// Fondo oscuro elegante macOS
if let bg = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 0.055, green: 0.075, blue: 0.125, alpha: 1),
        CGColor(red: 0.085, green: 0.115, blue: 0.195, alpha: 1)
    ] as CFArray,
    locations: [0.0, 1.0]
) {
    root.drawLinearGradient(bg, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])
}

let scene1 = makeVideoScene1()
let scene2 = makeVideoScene2()
let scene3 = makeVideoScene3()
let folder = makeFolderCGImage()

let stickerSubido = loadPNG(stickersDir.appendingPathComponent("sticker-subido.png"))
let stickerEditando = loadPNG(stickersDir.appendingPathComponent("sticker-editando.png"))
let stickerPendiente = loadPNG(stickersDir.appendingPathComponent("sticker-pendiente.png"))
let stickerFinal4K = loadPNG(stickersDir.appendingPathComponent("sticker-final4k.png"))

struct DemoItem {
    let label: String
    let base: CGImage
    let isThumb: Bool
    let sticker: CGImage?
}

let beforeItems: [DemoItem] = [
    DemoItem(label: "01_Hook_Reel.mp4", base: scene1, isThumb: true, sticker: nil),
    DemoItem(label: "02_Demo_App.mov", base: scene2, isThumb: true, sticker: nil),
    DemoItem(label: "03_B_Roll_Cam.mp4", base: scene3, isThumb: true, sticker: nil),
    DemoItem(label: "Renders_Cliente", base: folder, isThumb: false, sticker: nil)
]

let afterItems: [DemoItem] = [
    DemoItem(label: "01_Hook_Reel.mp4", base: scene1, isThumb: true, sticker: stickerSubido),
    DemoItem(label: "02_Demo_App.mov", base: scene2, isThumb: true, sticker: stickerEditando),
    DemoItem(label: "03_B_Roll_Cam.mp4", base: scene3, isThumb: true, sticker: stickerPendiente),
    DemoItem(label: "Renders_Cliente", base: folder, isThumb: false, sticker: stickerFinal4K)
]

func drawFinderWindowCard(
    in ctx: CGContext,
    frame: CGRect,
    badgeTitle: String,
    badgeColor: CGColor,
    subtitle: String,
    items: [DemoItem],
    highlightAfter: Bool
) {
    // Pill superior fuera de la ventana
    let pillW: CGFloat = 250
    let pillH: CGFloat = 34
    let pillRect = CGRect(x: frame.midX - pillW / 2, y: frame.maxY + 48, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 17, cornerHeight: 17, transform: nil)
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setFillColor(badgeColor)
    ctx.fillPath()
    ctx.restoreGState()
    drawText(badgeTitle, in: ctx, centerX: pillRect.midX, y: pillRect.midY, fontSize: 15, weight: .bold, color: .white, rounded: true)

    drawText(subtitle, in: ctx, centerX: frame.midX, y: frame.maxY + 24, fontSize: 13, weight: .regular, color: NSColor.white.withAlphaComponent(0.72))

    // Ventana Finder
    let winPath = CGPath(roundedRect: frame, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(winPath)
    ctx.setFillColor(CGColor(red: 0.115, green: 0.135, blue: 0.185, alpha: 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(winPath)
    ctx.setStrokeColor(highlightAfter ? CGColor(red: 0.25, green: 0.78, blue: 0.52, alpha: 0.55) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.setLineWidth(highlightAfter ? 2.0 : 1.2)
    ctx.strokePath()
    ctx.restoreGState()

    // Barra superior estilo macOS Finder
    let titleBarH: CGFloat = 46
    ctx.saveGState()
    ctx.addPath(winPath)
    ctx.clip()
    ctx.setFillColor(CGColor(red: 0.15, green: 0.175, blue: 0.235, alpha: 1))
    ctx.fill(CGRect(x: frame.minX, y: frame.maxY - titleBarH, width: frame.width, height: titleBarH))
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
    ctx.fill(CGRect(x: frame.minX, y: frame.maxY - titleBarH, width: frame.width, height: 1))
    ctx.restoreGState()

    // Semáforo macOS
    let dotY = frame.maxY - titleBarH / 2 - 6
    let dots: [(CGFloat, CGColor)] = [
        (frame.minX + 20, CGColor(red: 1.0, green: 0.37, blue: 0.34, alpha: 1)),
        (frame.minX + 40, CGColor(red: 1.0, green: 0.74, blue: 0.18, alpha: 1)),
        (frame.minX + 60, CGColor(red: 0.15, green: 0.80, blue: 0.25, alpha: 1))
    ]
    for (dx, col) in dots {
        ctx.setFillColor(col)
        ctx.fillEllipse(in: CGRect(x: dx, y: dotY, width: 12, height: 12))
    }

    drawText("Clips_Lanzamiento", in: ctx, centerX: frame.midX, y: frame.maxY - titleBarH / 2, fontSize: 15, weight: .semibold, color: NSColor.white.withAlphaComponent(0.90))

    // Grilla 2×2 de ítems
    let contentArea = CGRect(
        x: frame.minX + 36,
        y: frame.minY + 30,
        width: frame.width - 72,
        height: frame.height - titleBarH - 54
    )
    let colW = contentArea.width / 2
    let rowH = contentArea.height / 2

    for (idx, item) in items.enumerated() {
        let col = idx % 2
        let row = 1 - (idx / 2) // 0 arriba, 1 abajo
        let cellRect = CGRect(
            x: contentArea.minX + CGFloat(col) * colW,
            y: contentArea.minY + CGFloat(row) * rowH,
            width: colW,
            height: rowH
        )

        let tile = makeFinderTile(
            baseImage: item.base,
            isContentThumbnail: item.isThumb,
            overlayImage: item.sticker
        )

        let iconSize: CGFloat = 216
        let iconRect = CGRect(
            x: cellRect.midX - iconSize / 2,
            y: cellRect.midY - iconSize / 2 + 16,
            width: iconSize,
            height: iconSize
        )
        ctx.draw(tile, in: iconRect)

        // Etiqueta estilo Finder
        let labelPill = CGRect(x: cellRect.midX - 95, y: cellRect.minY + 18, width: 190, height: 26)
        if highlightAfter {
            let lp = CGPath(roundedRect: labelPill, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.saveGState()
            ctx.addPath(lp)
            ctx.setFillColor(CGColor(red: 0.14, green: 0.45, blue: 0.92, alpha: 0.30))
            ctx.fillPath()
            ctx.restoreGState()
        }
        drawText(item.label, in: ctx, centerX: cellRect.midX, y: labelPill.midY, fontSize: 14, weight: .medium, color: NSColor.white.withAlphaComponent(0.92))
    }
}

let leftFrame = CGRect(x: 56, y: 36, width: 700, height: 656)
let rightFrame = CGRect(x: 844, y: 36, width: 700, height: 656)

drawFinderWindowCard(
    in: root,
    frame: leftFrame,
    badgeTitle: "ANTES · FINDER ESTÁNDAR",
    badgeColor: CGColor(red: 0.32, green: 0.36, blue: 0.45, alpha: 1),
    subtitle: "Miniaturas sin contexto ni estado del flujo de edición",
    items: beforeItems,
    highlightAfter: false
)

drawFinderWindowCard(
    in: root,
    frame: rightFrame,
    badgeTitle: "DESPUÉS · CON FINDERSTAMP",
    badgeColor: CGColor(red: 0.09, green: 0.64, blue: 0.34, alpha: 1),
    subtitle: "Estampado real con QuickLook + CoreGraphics + Pack Starter",
    items: afterItems,
    highlightAfter: true
)

// Círculo central con flecha de transformación
let arrowCircle = CGRect(x: CGFloat(W) / 2 - 28, y: leftFrame.midY - 28, width: 56, height: 56)
root.saveGState()
root.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.5))
root.setFillColor(CGColor(red: 0.16, green: 0.52, blue: 0.98, alpha: 1))
root.fillEllipse(in: arrowCircle)
root.restoreGState()
drawText("→", in: root, centerX: arrowCircle.midX, y: arrowCircle.midY + 1, fontSize: 28, weight: .bold, color: .white)

guard let outputImage = root.makeImage(),
      let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Error al exportar \(outputURL.path)")
}
CGImageDestinationAddImage(dest, outputImage, nil)
guard CGImageDestinationFinalize(dest) else {
    fatalError("Error al finalizar PNG")
}

print("OK: \(outputURL.path) (\(outputImage.width)x\(outputImage.height))")
