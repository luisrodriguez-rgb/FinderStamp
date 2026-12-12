#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Genera stickers PNG RGBA estilo vinilo glossy con borde blanco die-cut
/// (a juego con el sticker "SUBIDO" generado con Nano Banana 3) para completar el Starter Pack.
struct StickerSpec {
    let filename: String
    let label: String
    let sfSymbol: String
    let topColor: (CGFloat, CGFloat, CGFloat)
    let bottomColor: (CGFloat, CGFloat, CGFloat)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Sources/FinderStampCore/Resources/BundledStickers",
    isDirectory: true
)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [StickerSpec] = [
    StickerSpec(
        filename: "sticker-editando.png",
        label: "EDITANDO",
        sfSymbol: "film.fill",
        topColor: (0.20, 0.58, 0.99),
        bottomColor: (0.09, 0.36, 0.88)
    ),
    StickerSpec(
        filename: "sticker-pendiente.png",
        label: "PENDIENTE",
        sfSymbol: "hourglass",
        topColor: (0.99, 0.68, 0.15),
        bottomColor: (0.88, 0.44, 0.05)
    ),
    StickerSpec(
        filename: "sticker-final4k.png",
        label: "FINAL 4K",
        sfSymbol: "sparkles",
        topColor: (0.64, 0.33, 0.98),
        bottomColor: (0.43, 0.16, 0.82)
    )
]

func renderDieCutSticker(_ spec: StickerSpec) throws -> CGImage {
    let width = 920
    let height = 330
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("No CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

    let outerRect = CGRect(x: 12, y: 12, width: width - 24, height: height - 24)
    let outerRadius = outerRect.height * 0.5
    let outerPath = CGPath(roundedRect: outerRect, cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil)

    // 1. Grueso borde blanco die-cut estilo vinilo (a juego con SUBIDO de Nano Banana 3)
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Cápsula interior con degradado vibrante
    let whiteBorder: CGFloat = 24
    let innerRect = outerRect.insetBy(dx: whiteBorder, dy: whiteBorder)
    let innerRadius = innerRect.height * 0.5
    let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(innerPath)
    ctx.clip()
    if let grad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: spec.topColor.0, green: spec.topColor.1, blue: spec.topColor.2, alpha: 1),
            CGColor(red: spec.bottomColor.0, green: spec.bottomColor.1, blue: spec.bottomColor.2, alpha: 1)
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: innerRect.midX, y: innerRect.maxY),
            end: CGPoint(x: innerRect.midX, y: innerRect.minY),
            options: []
        )
    }

    // 3. Reflejo glossy superior estilo pegatina vinilo
    let glossRect = CGRect(
        x: innerRect.minX + 18,
        y: innerRect.midY + 6,
        width: innerRect.width - 36,
        height: innerRect.height * 0.45
    )
    let glossPath = CGPath(
        roundedRect: glossRect,
        cornerWidth: glossRect.height * 0.48,
        cornerHeight: glossRect.height * 0.48,
        transform: nil
    )
    ctx.addPath(glossPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.fillPath()
    ctx.restoreGState()

    // 4. Sutil bisel interno luminoso
    ctx.saveGState()
    ctx.addPath(innerPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
    ctx.setLineWidth(4)
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Icono SF Symbol blanco a la izquierda + texto bold blanco
    let symbolConfig = NSImage.SymbolConfiguration(pointSize: 96, weight: .bold)
        .applying(.init(paletteColors: [.white]))
    let symbolImage = NSImage(systemSymbolName: spec.sfSymbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(symbolConfig)

    let fontSize: CGFloat = spec.label.count > 8 ? 96 : 108
    let baseFont = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
    let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor
    let font = NSFont(descriptor: roundedDesc, size: fontSize) ?? baseFont

    let attributed = NSAttributedString(
        string: spec.label,
        attributes: [
            .font: font,
            .foregroundColor: NSColor.white,
            .kern: 2.0
        ]
    )
    let line = CTLineCreateWithAttributedString(attributed)
    let textBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

    let iconBox: CGFloat = 104
    let gap: CGFloat = 28
    let totalContentWidth = iconBox + gap + textBounds.width
    let startX = innerRect.midX - totalContentWidth / 2.0

    if let symbolImage {
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let ratio = symbolImage.size.width / max(symbolImage.size.height, 1)
        let drawW = ratio >= 1 ? iconBox : iconBox * ratio
        let drawH = ratio >= 1 ? iconBox / ratio : iconBox
        let iconRect = NSRect(
            x: startX + (iconBox - drawW) / 2.0,
            y: innerRect.midY - drawH / 2.0,
            width: drawW,
            height: drawH
        )
        symbolImage.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }

    let textX = startX + iconBox + gap - textBounds.origin.x
    let textY = innerRect.midY - textBounds.height / 2.0 - textBounds.origin.y
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: textX, y: textY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    return ctx.makeImage()!
}

for spec in specs {
    let img = try renderDieCutSticker(spec)
    let outURL = outputDir.appendingPathComponent(spec.filename)
    guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("No destination")
    }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to write \(outURL.path)")
    }
    print("OK: \(outURL.path) (\(img.width)x\(img.height) RGBA)")
}
