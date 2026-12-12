import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import FinderStampCore

@Suite("FinderStampCore Strict Pixel, Engine & Finder Tests")
struct IconCompositorTests {

    // MARK: - 1 & 2. Badge Rendering & Text Overflow

    @Test("1. Renderiza un badge de estado RGBA con esquinas transparentes y cuerpo opaco")
    func badgeRenderingProducesAlphaCGImage() throws {
        let compositor = IconCompositor()
        let style = BadgeStyle(text: "SUBIDO", backgroundColor: .statusGreen)
        let image = try compositor.renderBadgeImage(style: style, targetWidth: 640)

        #expect(image.width == 640)
        #expect(image.height > 180)
        #expect(image.alphaInfo == .premultipliedLast)

        let topLeftCorner = pixelRGBA(in: image, topDownX: 0, topDownY: 0)
        let center = pixelRGBA(in: image, topDownX: image.width / 2, topDownY: image.height / 2)
        #expect(topLeftCorner.a == 0)
        #expect(center.a == 255)
    }

    @Test("2. Renderiza badge con texto vacío (fallback TAG) y texto largo sin desbordarse")
    func badgeRenderingHandlesEmptyAndLongTextWithoutOverflow() throws {
        let compositor = IconCompositor()

        let emptyBadge = try compositor.renderBadgeImage(
            style: BadgeStyle(text: "   ", backgroundColor: .statusAmber),
            targetWidth: 480
        )
        #expect(emptyBadge.width == 480)
        #expect(pixelStats(in: emptyBadge).opaqueCount > 1000)

        let longBadge = try compositor.renderBadgeImage(
            style: BadgeStyle(text: "REVISIÓN FINAL CLIENTE 4K ULTRA", backgroundColor: .statusPurple),
            targetWidth: 520
        )
        #expect(longBadge.width == 520)
        #expect(pixelRGBA(in: longBadge, topDownX: 0, topDownY: 0).a == 0)
        #expect(pixelStats(in: longBadge).opaqueCount > 1000)
    }

    // MARK: - 3 & 4. Pixel-Level Placement & Aspect Ratio Verification

    @Test("3. Coloca el sticker rojo exactamente en la esquina solicitada y deja limpias las opuestas")
    func compositePlacesStickerInExactRequestedCorner() throws {
        let compositor = IconCompositor()
        let blueBase = try makeSolidImage(
            width: 512,
            height: 512,
            color: CGColor(red: 0.05, green: 0.15, blue: 0.55, alpha: 1.0)
        )
        let redSticker = try makeSolidImage(
            width: 160,
            height: 160,
            color: CGColor(red: 0.95, green: 0.08, blue: 0.08, alpha: 1.0)
        )

        let cases: [(StampCorner, Range<Int>, Range<Int>, Range<Int>, Range<Int>)] = [
            // (corner, expectedX, expectedY, oppositeX, oppositeY) en coordenadas top-down
            (.topLeft,     30..<220,  30..<220,  290..<480, 290..<480),
            (.topRight,    290..<480, 30..<220,  30..<220,  290..<480),
            (.bottomLeft,  30..<220,  290..<480, 290..<480, 30..<220),
            (.bottomRight, 290..<480, 290..<480, 30..<220,  30..<220),
            (.center,      180..<330, 180..<330, 30..<100,  30..<100)
        ]

        for (corner, expX, expY, oppX, oppY) in cases {
            let config = StampConfiguration(
                canvasSize: 512,
                corner: corner,
                relativeScale: 0.32,
                edgeInsetRatio: 0.04,
                dropShadowEnabled: false,
                roundedThumbnailCorners: false
            )
            let output = try compositor.composite(
                baseImage: blueBase,
                isContentThumbnail: false,
                overlayImage: redSticker,
                isBadgeOverlay: false,
                configuration: config
            )
            #expect(countRedDominantPixels(in: output, xRange: expX, yRange: expY) > 0)
            #expect(countRedDominantPixels(in: output, xRange: oppX, yRange: oppY) == 0)
        }
    }

    @Test("4. Preserva proporciones 16:9 y 9:16 dejando márgenes transparentes exactos")
    func compositePreserves16x9And9x16AspectRatioWithTransparentMargins() throws {
        let compositor = IconCompositor()
        let greenOverlay = try makeSolidImage(
            width: 80,
            height: 80,
            color: CGColor(red: 0.1, green: 0.9, blue: 0.2, alpha: 1.0)
        )
        let config = StampConfiguration(
            canvasSize: 512,
            corner: .bottomRight,
            relativeScale: 0.25,
            dropShadowEnabled: false,
            roundedThumbnailCorners: true
        )

        // 16:9 horizontal -> bandas transparentes arriba y abajo, opaco en el centro
        let landscape = try makeSolidImage(
            width: 1920,
            height: 1080,
            color: CGColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 1.0)
        )
        let outLandscape = try compositor.composite(
            baseImage: landscape,
            isContentThumbnail: true,
            overlayImage: greenOverlay,
            isBadgeOverlay: false,
            configuration: config
        )
        #expect(outLandscape.width == 512 && outLandscape.height == 512)
        #expect(pixelRGBA(in: outLandscape, topDownX: 256, topDownY: 12).a == 0)
        #expect(pixelRGBA(in: outLandscape, topDownX: 256, topDownY: 500).a == 0)
        #expect(pixelRGBA(in: outLandscape, topDownX: 256, topDownY: 256).a == 255)

        // 9:16 vertical -> bandas transparentes a izquierda y derecha, opaco en el centro
        let portrait = try makeSolidImage(
            width: 1080,
            height: 1920,
            color: CGColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 1.0)
        )
        let outPortrait = try compositor.composite(
            baseImage: portrait,
            isContentThumbnail: true,
            overlayImage: greenOverlay,
            isBadgeOverlay: false,
            configuration: config
        )
        #expect(outPortrait.width == 512 && outPortrait.height == 512)
        #expect(pixelRGBA(in: outPortrait, topDownX: 12, topDownY: 256).a == 0)
        #expect(pixelRGBA(in: outPortrait, topDownX: 500, topDownY: 256).a == 0)
        #expect(pixelRGBA(in: outPortrait, topDownX: 256, topDownY: 256).a == 255)
    }

    @Test("5. Cálculo geométrico ancla el sticker dentro de la miniatura en cada esquina")
    func cornerAnchoringMath() {
        let bounds = CGRect(x: 100, y: 200, width: 800, height: 450)
        let stickerSize = CGSize(width: 200, height: 100)
        let inset: CGFloat = 20

        let bottomRight = IconCompositor.anchoredRect(size: stickerSize, in: bounds, corner: .bottomRight, inset: inset)
        #expect(bottomRight.origin.x == 680)
        #expect(bottomRight.origin.y == 220)

        let topLeft = IconCompositor.anchoredRect(size: stickerSize, in: bounds, corner: .topLeft, inset: inset)
        #expect(topLeft.origin.x == 120)
        #expect(topLeft.origin.y == 530)

        let center = IconCompositor.anchoredRect(size: stickerSize, in: bounds, corner: .center, inset: inset)
        #expect(center.midX == bounds.midX)
        #expect(center.midY == bounds.midY)
    }

    // MARK: - 6, 7 & 8. Error Handling & Codable Persistence

    @Test("6. Lanza errores explícitos cuando el archivo objetivo no existe")
    func missingFileThrowsExplicitErrors() async throws {
        let compositor = IconCompositor()
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nonexistent-\(UUID().uuidString).mp4")
        let badge = StickerItem(
            name: "Subido",
            kind: .badge(BadgeStyle(text: "SUBIDO", backgroundColor: .statusGreen))
        )

        await #expect(throws: IconCompositorError.self) {
            _ = try await compositor.composePreview(for: missingURL, sticker: badge)
        }
        await #expect(throws: IconCompositorError.self) {
            try await compositor.stamp(fileURL: missingURL, with: badge)
        }
        #expect(throws: IconCompositorError.self) {
            try compositor.restoreOriginalIcon(for: missingURL)
        }
    }

    @Test("7. Rechaza formatos no soportados al importar stickers")
    func storeRejectsUnsupportedStickerFormat() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampRejectTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let txtFile = tempDir.appendingPathComponent("nota.txt")
        try "hola".write(to: txtFile, atomically: true, encoding: .utf8)

        let store = StickerLibraryStore(
            baseDirectoryURL: tempDir.appendingPathComponent("Support", isDirectory: true),
            sharedContainerURL: tempDir.appendingPathComponent("Group", isDirectory: true)
        )

        await #expect(throws: StickerStoreError.self) {
            _ = try await store.importSticker(from: txtFile)
        }
    }

    @Test("8. Persistencia Codable completa de librería, configuración y handoff App Group")
    func storePersistsStickersConfigurationAndHandoffRoundTrip() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = StickerLibraryStore(
            baseDirectoryURL: tempRoot.appendingPathComponent("AppSupport", isDirectory: true),
            sharedContainerURL: tempRoot.appendingPathComponent("AppGroup", isDirectory: true)
        )

        var state = store.loadState()
        #expect(state.stickers.count == 10)

        let customSticker = StickerItem(
            name: "Cliente VIP",
            category: "Custom",
            kind: .badge(BadgeStyle(text: "VIP", backgroundColor: .statusPink))
        )
        state.stickers.insert(customSticker, at: 0)
        state.lastUsedStickerID = customSticker.id
        state.configuration = StampConfiguration(
            canvasSize: 512,
            corner: .topLeft,
            relativeScale: 0.35,
            edgeInsetRatio: 0.06,
            dropShadowEnabled: false,
            roundedThumbnailCorners: false,
            cleanExistingIconBeforeRestamp: true
        )
        try store.saveState(state)

        let reloaded = store.loadState()
        #expect(reloaded.stickers.count == 11)
        #expect(reloaded.stickers.first?.id == customSticker.id)
        #expect(reloaded.lastUsedStickerID == customSticker.id)
        #expect(reloaded.configuration == state.configuration)

        let handoff = SelectionHandoff(
            action: .applyLastSticker,
            filePaths: ["/tmp/demo-video.mp4", "/tmp/demo-folder"]
        )
        try store.writeHandoff(handoff)

        let readBack = store.readHandoff(clearAfterReading: true)
        #expect(readBack?.requestID == handoff.requestID)
        #expect(readBack?.action == .applyLastSticker)
        #expect(readBack?.filePaths == handoff.filePaths)
        #expect(store.readHandoff() == nil)
    }

    // MARK: - 9. Bundled Assets & App Logo Alpha Verification

    @Test("9. Pack Starter (4 stickers) y logo real (app-icon.png) tienen transparencia RGBA real")
    func bundledStarterStickersAndAppLogoHaveTrueAlphaTransparency() throws {
        let store = StickerLibraryStore()
        let compositor = IconCompositor(store: store)

        // Logo real de la app
        let logoURL = try #require(store.appLogoURL())
        let logoSource = try #require(CGImageSourceCreateWithURL(logoURL as CFURL, nil))
        let logoCG = try #require(CGImageSourceCreateImageAtIndex(logoSource, 0, nil))
        let logoStats = pixelStats(in: logoCG)
        #expect(logoStats.transparentCount > 0)
        #expect(logoStats.opaqueCount > 1000)

        // 4 stickers incluidos en el bundle
        let bundled = StickerLibraryStore.defaultStickers().filter {
            if case .bundledImage = $0.kind { return true }
            return false
        }
        #expect(bundled.count == 4)

        let baseVideoFrame = try makeSolidImage(
            width: 1920,
            height: 1080,
            color: CGColor(red: 0.14, green: 0.18, blue: 0.25, alpha: 1)
        )

        for sticker in bundled {
            let thumb = try compositor.renderStickerThumbnail(sticker, pixelSize: 256)
            let stats = pixelStats(in: thumb)
            #expect(thumb.width > 0 && thumb.height > 0)
            #expect(stats.transparentCount > 0)
            #expect(stats.opaqueCount > 500)

            let composed = try compositor.composite(
                baseImage: baseVideoFrame,
                isContentThumbnail: true,
                overlayImage: thumb,
                isBadgeOverlay: false,
                configuration: StampConfiguration(canvasSize: 512, corner: .bottomRight)
            )
            #expect(composed.width == 512 && composed.height == 512)
        }
    }

    // MARK: - 10 & 11. Real Stamping, Restamping & 10+ Batch Concurrency

    @Test("10. Estampa, re-estampa y restaura íconos reales en archivo y carpeta temporal")
    func realStampRestampAndRestoreOnFileAndFolder() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampIconTest-\(UUID().uuidString)", isDirectory: true)
        let targetFolder = tempDir.appendingPathComponent("Carpeta_Clip", isDirectory: true)
        try FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let testFile = tempDir.appendingPathComponent("clip_demo.txt")
        try "demo".write(to: testFile, atomically: true, encoding: .utf8)

        let store = StickerLibraryStore(
            baseDirectoryURL: tempDir.appendingPathComponent("Support", isDirectory: true),
            sharedContainerURL: tempDir.appendingPathComponent("Group", isDirectory: true)
        )
        let compositor = IconCompositor(store: store)
        let sticker1 = StickerItem(
            name: "Editando",
            kind: .badge(BadgeStyle(text: "EDITANDO", backgroundColor: .statusBlue)),
            finderSyncBadgeID: "editing"
        )
        let sticker2 = StickerItem(
            name: "Subido",
            kind: .badge(BadgeStyle(text: "SUBIDO", backgroundColor: .statusGreen)),
            finderSyncBadgeID: "uploaded"
        )

        try await compositor.stamp(fileURL: testFile, with: sticker1, configuration: StampConfiguration(canvasSize: 512))
        try await compositor.stamp(fileURL: targetFolder, with: sticker1, configuration: StampConfiguration(canvasSize: 512))
        #expect(store.loadDynamicBadges()[testFile.standardizedFileURL.path] == "editing")
        #expect(store.loadDynamicBadges()[targetFolder.standardizedFileURL.path] == "editing")

        // Re-estampar sin acumular stickers
        try await compositor.stamp(fileURL: testFile, with: sticker2, configuration: StampConfiguration(canvasSize: 512))
        try await compositor.stamp(fileURL: targetFolder, with: sticker2, configuration: StampConfiguration(canvasSize: 512))
        #expect(store.loadDynamicBadges()[testFile.standardizedFileURL.path] == "uploaded")
        #expect(store.loadDynamicBadges()[targetFolder.standardizedFileURL.path] == "uploaded")

        try compositor.restoreOriginalIcon(for: testFile)
        try compositor.restoreOriginalIcon(for: targetFolder)
        #expect(store.loadDynamicBadges()[testFile.standardizedFileURL.path] == nil)
        #expect(store.loadDynamicBadges()[targetFolder.standardizedFileURL.path] == nil)
    }

    @Test("11. Lote de 10+ archivos preserva orden, reporta progreso 100% y maneja fallo parcial")
    func batchStampHandlesPartialFailurePreservesOrderAndReportsProgress() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampBatchTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var realFiles: [URL] = []
        for idx in 1...10 {
            let url = tempDir.appendingPathComponent("clip_\(idx).txt")
            try "clip \(idx)".write(to: url, atomically: true, encoding: .utf8)
            realFiles.append(url)
        }

        let missingURL = tempDir.appendingPathComponent("archivo_inexistente.mp4")
        var batchInput = realFiles
        batchInput.insert(missingURL, at: 5)

        let store = StickerLibraryStore(
            baseDirectoryURL: tempDir.appendingPathComponent("Support", isDirectory: true),
            sharedContainerURL: tempDir.appendingPathComponent("Group", isDirectory: true)
        )
        let compositor = IconCompositor(store: store)
        let sticker = StickerItem(
            name: "Subido",
            kind: .badge(BadgeStyle(text: "SUBIDO", backgroundColor: .statusGreen)),
            finderSyncBadgeID: "uploaded"
        )

        actor ProgressRecorder {
            var updates: [BatchProgress] = []
            func append(_ progress: BatchProgress) { updates.append(progress) }
            func snapshot() -> [BatchProgress] { updates }
        }
        let recorder = ProgressRecorder()

        let summary = await compositor.stampBatch(
            fileURLs: batchInput,
            with: sticker,
            configuration: StampConfiguration(canvasSize: 512),
            maxConcurrency: 4
        ) { progress in
            Task { await recorder.append(progress) }
        }

        // Esperamos brevemente a que las Tasks de progreso concluyan
        try await Task.sleep(for: .milliseconds(50))
        let recorded = await recorder.snapshot()

        #expect(summary.results.count == 11)
        #expect(summary.succeededCount == 10)
        #expect(summary.failedCount == 1)
        #expect(!summary.allSucceeded)
        #expect(summary.results.map(\.url) == batchInput)
        #expect(summary.results[5].succeeded == false)
        #expect(summary.results[5].errorDescription != nil)
        #expect(recorded.count == 11)
        #expect(recorded.map(\.completed).max() == 11)

        let restoreSummary = await compositor.restoreBatch(fileURLs: realFiles, maxConcurrency: 4)
        #expect(restoreSummary.allSucceeded)
        #expect(restoreSummary.succeededCount == 10)
    }

    // MARK: - 12. Finder AppleEvent Descriptor Parsing

    @Test("12. FinderSelectionReader parsea descriptores AppleEvent con espacios, Unicode y deduplicación")
    func finderSelectionReaderParsesDescriptorsWithUnicodeSpacesAndDeduplication() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampAE-\(UUID().uuidString)", isDirectory: true)
        let folderURL = tempDir.appendingPathComponent("Carpeta Final 🚀", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("Video Edición 4K.mov")
        try "video".write(to: fileURL, atomically: true, encoding: .utf8)

        let list = NSAppleEventDescriptor.list()
        list.insert(NSAppleEventDescriptor(string: fileURL.path), at: 1)
        list.insert(NSAppleEventDescriptor(string: fileURL.path), at: 2) // Duplicado
        list.insert(NSAppleEventDescriptor(string: tempDir.appendingPathComponent("no_existe.mp4").path), at: 3)
        list.insert(NSAppleEventDescriptor(string: folderURL.path), at: 4)

        let parsed = FinderSelectionReader.extractURLs(from: list)
        #expect(parsed.count == 2)
        #expect(parsed[0] == fileURL.standardizedFileURL)
        #expect(parsed[1] == folderURL.standardizedFileURL)

        let singleDescriptor = NSAppleEventDescriptor(string: fileURL.path)
        let parsedSingle = FinderSelectionReader.extractURLs(from: singleDescriptor)
        #expect(parsedSingle == [fileURL.standardizedFileURL])
    }

    // MARK: - 13. SVG Rasterization with True Transparency

    @Test("13. SVGRasterizer rasteriza SVG con transparencia RGBA real en el fondo")
    @MainActor
    func svgRasterizerProducesTransparentAlphaPNG() async throws {
        // Asegura que NSApplication esté inicializada para WebKit off-screen snapshot
        _ = NSApplication.shared

        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
          <circle cx="50" cy="50" r="34" fill="#FF2D55"/>
        </svg>
        """
        let rasterizer = SVGRasterizer()
        let cgImage = try await rasterizer.rasterize(svgMarkup: svg, pixelSize: 256)

        #expect(cgImage.width == 256)
        #expect(cgImage.height == 256)

        let corner = pixelRGBA(in: cgImage, topDownX: 2, topDownY: 2)
        let center = pixelRGBA(in: cgImage, topDownX: 128, topDownY: 128)
        #expect(corner.a == 0)
        #expect(center.a > 200)
        #expect(center.r > 180)
    }

    // MARK: - 14, 15 & 16. Top/Bottom Center, Rotation, Fine Offset & Legacy Codable

    @Test("14. Coloca el sticker en Arriba centro (.topCenter) y Abajo centro (.bottomCenter)")
    func compositePlacesStickerInTopCenterAndBottomCenter() throws {
        let compositor = IconCompositor()
        let blueBase = try makeSolidImage(
            width: 512,
            height: 512,
            color: CGColor(red: 0.05, green: 0.15, blue: 0.55, alpha: 1.0)
        )
        let redSticker = try makeSolidImage(
            width: 160,
            height: 160,
            color: CGColor(red: 0.95, green: 0.08, blue: 0.08, alpha: 1.0)
        )

        let bottomCenterOut = try compositor.composite(
            baseImage: blueBase,
            isContentThumbnail: false,
            overlayImage: redSticker,
            isBadgeOverlay: false,
            configuration: StampConfiguration(
                canvasSize: 512,
                corner: .bottomCenter,
                relativeScale: 0.30,
                edgeInsetRatio: 0.04,
                dropShadowEnabled: false,
                roundedThumbnailCorners: false
            )
        )
        #expect(countRedDominantPixels(in: bottomCenterOut, xRange: 200..<312, yRange: 330..<485) > 2000)
        #expect(countRedDominantPixels(in: bottomCenterOut, xRange: 200..<312, yRange: 25..<180) == 0)
        #expect(countRedDominantPixels(in: bottomCenterOut, xRange: 20..<90, yRange: 330..<485) == 0)

        let topCenterOut = try compositor.composite(
            baseImage: blueBase,
            isContentThumbnail: false,
            overlayImage: redSticker,
            isBadgeOverlay: false,
            configuration: StampConfiguration(
                canvasSize: 512,
                corner: .topCenter,
                relativeScale: 0.30,
                edgeInsetRatio: 0.04,
                dropShadowEnabled: false,
                roundedThumbnailCorners: false
            )
        )
        #expect(countRedDominantPixels(in: topCenterOut, xRange: 200..<312, yRange: 25..<180) > 2000)
        #expect(countRedDominantPixels(in: topCenterOut, xRange: 200..<312, yRange: 330..<485) == 0)
    }

    @Test("15. Aplica inclinación (-15°) y desplazamiento fino (+0.20 abajo) con píxeles exactos")
    func compositeAppliesRotationAndFineOffsetCleanly() throws {
        let compositor = IconCompositor()
        let blueBase = try makeSolidImage(
            width: 512,
            height: 512,
            color: CGColor(red: 0.05, green: 0.15, blue: 0.55, alpha: 1.0)
        )
        let redSticker = try makeSolidImage(
            width: 220,
            height: 90,
            color: CGColor(red: 0.95, green: 0.08, blue: 0.08, alpha: 1.0)
        )

        let output = try compositor.composite(
            baseImage: blueBase,
            isContentThumbnail: false,
            overlayImage: redSticker,
            isBadgeOverlay: false,
            configuration: StampConfiguration(
                canvasSize: 512,
                corner: .center,
                relativeScale: 0.44,
                rotationDegrees: -15.0,
                offsetX: 0.0,
                offsetY: 0.20,
                dropShadowEnabled: true,
                roundedThumbnailCorners: false
            )
        )

        let lowerCenterRed = countRedDominantPixels(in: output, xRange: 170..<340, yRange: 300..<430)
        let upperCenterRed = countRedDominantPixels(in: output, xRange: 170..<340, yRange: 80..<200)
        let totalRed = countRedDominantPixels(in: output, xRange: 0..<512, yRange: 0..<512)

        #expect(lowerCenterRed > 3000)
        #expect(upperCenterRed == 0)
        #expect(totalRed > 5000)
    }

    @Test("16. StampConfiguration decodifica JSON antiguo sin rotación ni desplazamiento con defaults seguros")
    func stampConfigurationDecodesLegacyJSONWithoutRotationOrOffset() throws {
        let legacyJSON = """
        {
          "canvasSize": 512,
          "corner": "bottomRight",
          "relativeScale": 0.45,
          "edgeInsetRatio": 0.05,
          "dropShadowEnabled": false,
          "roundedThumbnailCorners": true,
          "cleanExistingIconBeforeRestamp": false
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(StampConfiguration.self, from: legacyJSON)
        #expect(decoded.canvasSize == 512)
        #expect(decoded.corner == .bottomRight)
        #expect(decoded.relativeScale == 0.45)
        #expect(decoded.dropShadowEnabled == false)
        #expect(decoded.cleanExistingIconBeforeRestamp == false)
        #expect(decoded.rotationDegrees == 0.0)
        #expect(decoded.offsetX == 0.0)
        #expect(decoded.offsetY == 0.0)
    }

    // MARK: - Pixel Inspection & Synthetic Image Helpers

    private func makeSolidImage(width: Int, height: Int, color: CGColor) throws -> CGImage {
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(ctx.makeImage())
    }

    /// Devuelve los bytes RGBA en orden top-down (fila 0 = borde superior visual).
    private func extractTopDownRGBA(from image: CGImage) -> [UInt8] {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return pixels
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }

    private func pixelRGBA(in image: CGImage, topDownX x: Int, topDownY y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let pixels = extractTopDownRGBA(from: image)
        let cx = max(0, min(x, image.width - 1))
        let cy = max(0, min(y, image.height - 1))
        let idx = (cy * image.width + cx) * 4
        return (pixels[idx], pixels[idx + 1], pixels[idx + 2], pixels[idx + 3])
    }

    private func pixelStats(in image: CGImage) -> (transparentCount: Int, opaqueCount: Int) {
        let pixels = extractTopDownRGBA(from: image)
        var transparent = 0
        var opaque = 0
        for i in stride(from: 3, to: pixels.count, by: 4) {
            let a = pixels[i]
            if a == 0 { transparent += 1 }
            else if a > 200 { opaque += 1 }
        }
        return (transparent, opaque)
    }

    private func countRedDominantPixels(in image: CGImage, xRange: Range<Int>, yRange: Range<Int>) -> Int {
        let pixels = extractTopDownRGBA(from: image)
        var count = 0
        for y in yRange {
            for x in xRange {
                let idx = (y * image.width + x) * 4
                if pixels[idx + 3] > 200 && pixels[idx] > 190 && pixels[idx + 2] < 70 {
                    count += 1
                }
            }
        }
        return count
    }
}
