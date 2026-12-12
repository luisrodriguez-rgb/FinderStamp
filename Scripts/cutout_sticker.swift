#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Convierte un sticker generado por Nano Banana 3 sobre fondo negro sólido (#000000)
/// con borde blanco die-cut en un PNG RGBA transparente sin halo y recortado al contenido.
///
/// Uso:
///   swift Scripts/cutout_sticker.swift input.jpg output.png [padding]
let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("Uso: swift cutout_sticker.swift <input> <output.png> [padding]\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: args[1])
let outputURL = URL(fileURLWithPath: args[2])
let padding = args.count >= 4 ? (Int(args[3]) ?? 16) : 16

guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, nil),
      let srcImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fputs("Error: no se pudo leer \(inputURL.path)\n", stderr)
    exit(1)
}

let width = srcImage.width
let height = srcImage.height
let bytesPerPixel = 4
let bytesPerRow = width * bytesPerPixel
var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: &pixels,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Error: no se pudo crear CGContext\n", stderr)
    exit(1)
}

ctx.draw(srcImage, in: CGRect(x: 0, y: 0, width: width, height: height))

// 1. Flood-fill exterior desde los 4 bordes para identificar exclusivamente el fondo negro exterior
//    (sin tocar negros internos del diseño del sticker).
var visited = [Bool](repeating: false, count: width * height)
var isBackground = [Bool](repeating: false, count: width * height)
var queue: [Int] = []
queue.reserveCapacity(width * height / 2)

@inline(__always)
func maxChannel(at idx: Int) -> UInt8 {
    let base = idx * 4
    return max(pixels[base], max(pixels[base + 1], pixels[base + 2]))
}

let bgThreshold: UInt8 = 34

func trySeed(_ x: Int, _ y: Int) {
    let idx = y * width + x
    if !visited[idx] && maxChannel(at: idx) <= bgThreshold {
        visited[idx] = true
        isBackground[idx] = true
        queue.append(idx)
    }
}

for x in 0..<width {
    trySeed(x, 0)
    trySeed(x, height - 1)
}
for y in 0..<height {
    trySeed(0, y)
    trySeed(width - 1, y)
}

var head = 0
while head < queue.count {
    let idx = queue[head]
    head += 1
    let x = idx % width
    let y = idx / width

    let neighbors = [
        (x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)
    ]
    for (nx, ny) in neighbors {
        guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
        let nIdx = ny * width + nx
        if !visited[nIdx] && maxChannel(at: nIdx) <= bgThreshold {
            visited[nIdx] = true
            isBackground[nIdx] = true
            queue.append(nIdx)
        }
    }
}

// 2. Descontaminación suave del borde exterior (anti-aliasing negro -> blanco sin halo oscuro).
//    Los píxeles adyacentes al fondo con luminancia intermedia sobre el borde blanco se
//    convierten a blanco puro con alfa proporcional a su luminancia.
var borderRing = [Bool](repeating: false, count: width * height)
for y in 1..<(height - 1) {
    for x in 1..<(width - 1) {
        let idx = y * width + x
        guard !isBackground[idx] else { continue }
        if isBackground[idx - 1] || isBackground[idx + 1] || isBackground[idx - width] || isBackground[idx + width] {
            borderRing[idx] = true
        }
    }
}
// Expandir 2px hacia adentro para cubrir el anti-aliasing del JPEG
var edgeSoft = borderRing
for _ in 0..<2 {
    var next = edgeSoft
    for y in 1..<(height - 1) {
        for x in 1..<(width - 1) {
            let idx = y * width + x
            guard !isBackground[idx], !edgeSoft[idx] else { continue }
            if edgeSoft[idx - 1] || edgeSoft[idx + 1] || edgeSoft[idx - width] || edgeSoft[idx + width] {
                next[idx] = true
            }
        }
    }
    edgeSoft = next
}

var minX = width, minY = height, maxX = 0, maxY = 0

for y in 0..<height {
    for x in 0..<width {
        let idx = y * width + x
        let base = idx * 4
        if isBackground[idx] {
            pixels[base] = 0
            pixels[base + 1] = 0
            pixels[base + 2] = 0
            pixels[base + 3] = 0
        } else {
            if edgeSoft[idx] {
                let r = Int(pixels[base])
                let g = Int(pixels[base + 1])
                let b = Int(pixels[base + 2])
                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                // Si es gris/blanco del borde die-cut, deshacemos el premultiplicado contra negro
                if maxC - minC < 28 && maxC < 245 {
                    let alpha = max(0.0, min(1.0, Double(maxC - 20) / 220.0))
                    let aByte = UInt8(round(alpha * 255.0))
                    // En RGBA premultiplicado, blanco puro (255) * alpha = aByte
                    pixels[base] = aByte
                    pixels[base + 1] = aByte
                    pixels[base + 2] = aByte
                    pixels[base + 3] = aByte
                }
            }
            if pixels[base + 3] > 8 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }
}

guard maxX >= minX, maxY >= minY, let fullRGBA = ctx.makeImage() else {
    fputs("Error: no se detectó contenido visible\n", stderr)
    exit(1)
}

let cropX = max(0, minX - padding)
let cropY = max(0, minY - padding)
let cropW = min(width - cropX, (maxX - minX + 1) + padding * 2)
let cropH = min(height - cropY, (maxY - minY + 1) + padding * 2)

let cropped = fullRGBA.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) ?? fullRGBA

try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fputs("Error: no se pudo crear destino PNG\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(dest, cropped, nil)
guard CGImageDestinationFinalize(dest) else {
    fputs("Error: fallo al escribir PNG\n", stderr)
    exit(1)
}

print("OK: \(outputURL.path) (\(cropped.width)x\(cropped.height) RGBA)")
