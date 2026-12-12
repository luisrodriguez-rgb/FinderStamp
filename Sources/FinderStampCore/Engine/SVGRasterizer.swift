import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WebKit

public enum SVGRasterizerError: LocalizedError, Sendable {
    case unreadableSVGFile(URL)
    case snapshotFailed(String)
    case pngEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableSVGFile(let url):
            "No se pudo leer el archivo SVG: \(url.lastPathComponent)."
        case .snapshotFailed(let reason):
            "No se pudo rasterizar el SVG: \(reason)."
        case .pngEncodingFailed:
            "No se pudo codificar el SVG rasterizado a PNG."
        }
    }
}

/// Rasterizador nativo de SVG con transparencia real usando `WKWebView` + `<canvas>` HTML5.
///
/// Se ejecuta únicamente al importar un archivo `.svg` a la librería para generar una copia
/// PNG RGBA de tamaño exacto (por defecto 1024×1024) en caché, independiente de la escala
/// Retina de la pantalla y sin requerir una `NSWindow` visible.
@MainActor
public final class SVGRasterizer: NSObject {
    public override init() {
        super.init()
    }

    /// Rasteriza un archivo `.svg` a un `CGImage` cuadrado con fondo 100% transparente.
    public func rasterize(svgURL: URL, pixelSize: Int = 1024) async throws -> CGImage {
        guard let svgMarkup = try? String(contentsOf: svgURL, encoding: .utf8),
              !svgMarkup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SVGRasterizerError.unreadableSVGFile(svgURL)
        }

        return try await rasterize(svgMarkup: svgMarkup, pixelSize: pixelSize)
    }

    /// Rasteriza markup SVG directamente a `CGImage` transparente de dimensiones exactas `pixelSize × pixelSize`.
    public func rasterize(svgMarkup: String, pixelSize: Int = 1024) async throws -> CGImage {
        let clampedSize = max(64, min(pixelSize, 2048))
        let normalizedSVG = ensureSVGNamespace(svgMarkup)
        let svgBase64 = Data(normalizedSVG.utf8).base64EncodedString()

        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = true

        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: clampedSize, height: clampedSize),
            configuration: config
        )

        let loader = NavigationWaiter()
        webView.navigationDelegate = loader
        try await loader.load(
            html: "<!DOCTYPE html><html><head><meta charset='utf-8'></head><body></body></html>",
            in: webView
        )

        let script = """
        return await new Promise((resolve, reject) => {
            const img = new Image();
            img.onload = () => {
                const canvas = document.createElement('canvas');
                canvas.width = size;
                canvas.height = size;
                const ctx = canvas.getContext('2d');
                ctx.clearRect(0, 0, size, size);

                const nw = img.naturalWidth > 0 ? img.naturalWidth : size;
                const nh = img.naturalHeight > 0 ? img.naturalHeight : size;
                const scale = Math.min(size / nw, size / nh);
                const dw = nw * scale;
                const dh = nh * scale;
                const dx = (size - dw) / 2;
                const dy = (size - dh) / 2;

                ctx.drawImage(img, dx, dy, dw, dh);
                const dataURL = canvas.toDataURL('image/png');
                const prefix = 'data:image/png;base64,';
                if (!dataURL.startsWith(prefix)) {
                    reject('Canvas did not return PNG data URL');
                    return;
                }
                resolve(dataURL.slice(prefix.length));
            };
            img.onerror = () => reject('No se pudo decodificar el archivo SVG');
            img.src = 'data:image/svg+xml;base64,' + svgBase64;
        });
        """

        let rawBase64: Any?
        do {
            rawBase64 = try await webView.callAsyncJavaScript(
                script,
                arguments: [
                    "svgBase64": svgBase64,
                    "size": clampedSize
                ],
                in: nil,
                contentWorld: .page
            )
        } catch {
            throw SVGRasterizerError.snapshotFailed(error.localizedDescription)
        }

        guard let pngBase64 = rawBase64 as? String,
              let pngData = Data(base64Encoded: pngBase64),
              let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw SVGRasterizerError.snapshotFailed("No se pudo decodificar el PNG RGBA generado desde el SVG.")
        }

        return cgImage
    }

    /// Codifica un `CGImage` a datos PNG con canal alfa intacto.
    public nonisolated static func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw SVGRasterizerError.pngEncodingFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw SVGRasterizerError.pngEncodingFailed
        }
        return data as Data
    }

    private func ensureSVGNamespace(_ markup: String) -> String {
        let lower = markup.lowercased()
        if lower.contains("xmlns=") {
            return markup
        }
        if let range = markup.range(of: "<svg", options: [.caseInsensitive]) {
            var updated = markup
            updated.insert(contentsOf: " xmlns=\"http://www.w3.org/2000/svg\"", at: range.upperBound)
            return updated
        }
        return markup
    }
}

// MARK: - Navigation Waiter

@MainActor
private final class NavigationWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func load(html: String, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: SVGRasterizerError.snapshotFailed(error.localizedDescription))
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: SVGRasterizerError.snapshotFailed(error.localizedDescription))
        continuation = nil
    }
}
