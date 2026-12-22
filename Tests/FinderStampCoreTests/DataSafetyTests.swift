import AppKit
import Foundation
import Testing
@testable import FinderStampCore

@Suite("Seguridad de datos: apps firmadas y librería")
struct DataSafetyTests {
    private let root: URL
    private let store: StickerLibraryStore
    private let compositor: IconCompositor
    private let config = StampConfiguration(canvasSize: 512)
    private let uploaded = StickerItem(
        name: "Subido",
        kind: .badge(BadgeStyle(text: "SUBIDO", backgroundColor: .statusGreen)),
        finderSyncBadgeID: "uploaded"
    )
    private let editing = StickerItem(
        name: "Editando",
        kind: .badge(BadgeStyle(text: "EDITANDO", backgroundColor: .statusBlue)),
        finderSyncBadgeID: "editing"
    )

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampSafety-\(UUID().uuidString)", isDirectory: true)
        store = StickerLibraryStore(
            baseDirectoryURL: root.appendingPathComponent("Support", isDirectory: true),
            sharedContainerURL: root.appendingPathComponent("Group", isDirectory: true)
        )
        compositor = IconCompositor(store: store)
    }

    // MARK: - Apps firmadas

    @Test("No estampa una app firmada y deja su firma válida")
    func signedAppIsRejectedAndKeepsValidSignature() async throws {
        defer { cleanUp() }
        let app = root.appendingPathComponent("Demo.app", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"),
            to: macOS.appendingPathComponent("Demo")
        )
        let plist = ["CFBundleExecutable": "Demo", "CFBundleIdentifier": "test.demo", "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(plist).write(to: app.appendingPathComponent("Contents/Info.plist"))
        #expect(try codesign("--force", "--sign", "-", app.path) == 0)
        #expect(try codesign("--verify", "--strict", app.path) == 0)

        let summary = await compositor.stampBatch(fileURLs: [app], with: uploaded, configuration: config)
        #expect(summary.failedCount == 1)
        #expect(summary.results[0].errorDescription?.contains("firma") == true)
        await #expect(throws: IconCompositorError.self) {
            try await compositor.stamp(fileURL: app, with: uploaded, configuration: config)
        }
        #expect(try codesign("--verify", "--strict", app.path) == 0)
    }

    @Test("Los paquetes de documentos sin firma, como una librería de Final Cut, sí se estampan")
    func unsignedPackageIsStillStamped() async throws {
        defer { cleanUp() }
        let library = try makeFolder("Boda.fcpbundle")
        let summary = await compositor.stampBatch(fileURLs: [library], with: uploaded, configuration: config)
        #expect(summary.allSucceeded)
    }

    // MARK: - Librería

    @Test("Un valor desconocido no borra los stickers y deja una copia intacta")
    func unknownValuesKeepStickersAndBackup() throws {
        defer { cleanUp() }
        var state = store.loadState()
        let mine = StickerItem(name: "Mio", kind: .badge(BadgeStyle(text: "MIO", backgroundColor: .statusPink)))
        let future = StickerItem(name: "Futuro", kind: .bundledImage(resourceName: "x"))
        state.stickers = [mine, future]
        state.lastUsedStickerID = mine.id
        try store.saveState(state)

        let library = store.baseDirectoryURL.appendingPathComponent("library.json")
        let edited = try String(contentsOf: library, encoding: .utf8)
            .replacingOccurrences(of: "\"bottomRight\"", with: "\"esquinaFutura\"")
            .replacingOccurrences(of: "\"bundledImage\"", with: "\"tipoFuturo\"")
        try edited.write(to: library, atomically: true, encoding: .utf8)

        let loaded = store.loadState()
        #expect(loaded.stickers.map(\.id) == [mine.id])
        #expect(loaded.lastUsedStickerID == mine.id)
        #expect(loaded.configuration == StampConfiguration())
        #expect(try backups() == [edited])

        // La librería recuperada ya es válida: volver a abrirla no genera más copias.
        #expect(store.loadState().stickers.map(\.id) == [mine.id])
        #expect(try backups().count == 1)
    }

    @Test("Un library.json ilegible se respalda antes de volver a los stickers de fábrica")
    func corruptLibraryIsBackedUp() throws {
        defer { cleanUp() }
        let library = store.baseDirectoryURL.appendingPathComponent("library.json")
        try "{ truncado".write(to: library, atomically: true, encoding: .utf8)

        #expect(store.loadState().stickers.count == StickerLibraryStore.defaultStickers().count)
        #expect(try backups() == ["{ truncado"])
    }

    @Test("El primer arranque sin librería no crea respaldos")
    func firstLaunchCreatesNoBackup() throws {
        defer { cleanUp() }
        _ = store.loadState()
        #expect(try backups().isEmpty)
    }

    // MARK: - Utilidades

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    private func makeFile(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try name.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func makeFolder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func backups() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: store.baseDirectoryURL, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("library-respaldo-") }
            .map { try String(contentsOf: $0, encoding: .utf8) }
    }

    private func codesign(_ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
