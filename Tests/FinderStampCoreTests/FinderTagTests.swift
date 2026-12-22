import Foundation
import Testing
@testable import FinderStampCore

@Suite("Etiquetas nativas de Finder")
struct FinderTagTests {
    private let root: URL
    private let store: StickerLibraryStore
    private let compositor: IconCompositor
    private let config = StampConfiguration(canvasSize: 512)
    private let uploaded = StickerItem(name: "Subido", kind: .badge(BadgeStyle(text: "SUBIDO", backgroundColor: .statusGreen)))
    private let pending = StickerItem(name: "Pendiente", kind: .badge(BadgeStyle(text: "PENDIENTE", backgroundColor: .statusAmber)))

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampTags-\(UUID().uuidString)", isDirectory: true)
        store = StickerLibraryStore(
            baseDirectoryURL: root.appendingPathComponent("Support", isDirectory: true),
            sharedContainerURL: root.appendingPathComponent("Group", isDirectory: true)
        )
        compositor = IconCompositor(store: store)
    }

    @Test("Cada sticker de fábrica tiene la etiqueta del estado que muestra")
    func bundledStickersMapToVisibleStatus() {
        let tags = StickerLibraryStore.defaultStickers().map(\.finderTag)
        #expect(tags == [
            FinderTag(name: "Subido", color: .green),
            FinderTag(name: "Editando", color: .blue),
            FinderTag(name: "Pendiente", color: .orange),
            FinderTag(name: "Final 4K", color: .purple),
            FinderTag(name: "Subido", color: .green),
            FinderTag(name: "Pendiente", color: .orange),
            FinderTag(name: "Editando", color: .blue),
            FinderTag(name: "Revisión", color: .purple),
            FinderTag(name: "Aprobado", color: .green),
            FinderTag(name: "Urgente", color: .red)
        ])
        #expect(StickerItem(name: "a\nb", kind: uploaded.kind).finderTag?.name == "a b")
        #expect(StickerItem(name: " ", kind: uploaded.kind).finderTag == nil)
        #expect(StickerItem(name: "logo", kind: .image(originalFilename: "x.png", rasterizedFilename: nil)).finderTag == nil)
    }

    @Test("Cambiar de estado reemplaza solo la etiqueta de FinderStamp y conserva las del usuario con su color")
    func restampReplacesOnlyOwnTag() async throws {
        defer { cleanUp() }
        let file = try makeFile("clip.txt")
        try setTags(["Cliente\n3", "Sin color"], on: file)

        #expect(await stamp(file, uploaded))
        #expect(try rawTags(of: file) == ["Cliente\n3", "Sin color\n0", "Subido\n2"])
        #expect(await stamp(file, pending))
        #expect(try rawTags(of: file) == ["Cliente\n3", "Sin color\n0", "Pendiente\n7"])

        #expect(await compositor.restoreBatch(fileURLs: [file]).allSucceeded)
        #expect(try rawTags(of: file) == ["Cliente\n3", "Sin color\n0"])
        #expect(try ExtendedAttribute.read("com.finderstamp.status-tag", atPath: file.path) == nil)
    }

    @Test("Una etiqueta igual que ya era del usuario no se duplica ni se borra")
    func preexistingSameTagBelongsToUser() async throws {
        defer { cleanUp() }
        let file = try makeFile("clip.txt")
        try setTags(["subido\n6"], on: file)

        #expect(await stamp(file, uploaded))
        #expect(try rawTags(of: file) == ["subido\n6"])
        #expect(await compositor.restoreBatch(fileURLs: [file]).allSucceeded)
        #expect(try rawTags(of: file) == ["subido\n6"])
    }

    @Test("Deshacer recupera la etiqueta anterior y respeta las que el usuario añadió después")
    func undoRestoresPreviousTag() async throws {
        defer { cleanUp() }
        let file = try makeFile("clip.txt")
        #expect(await stamp(file, uploaded))
        let second = await compositor.stampBatch(fileURLs: [file], with: pending, configuration: config)
        try setTags(["Pendiente\n7", "Cliente\n3"], on: file)

        #expect(await compositor.undoBatch(second.results.compactMap(\.previousIcon)).allSucceeded)
        #expect(try rawTags(of: file) == ["Cliente\n3", "Subido\n2"])
    }

    @Test("Con la opción desactivada no etiqueta, y retira el estado anterior para que no quede obsoleto")
    func disabledOptionAddsNoTag() async throws {
        defer { cleanUp() }
        let file = try makeFile("clip.txt")
        var disabled = config
        disabled.addFinderTag = false

        #expect(await compositor.stampBatch(fileURLs: [file], with: uploaded, configuration: disabled).allSucceeded)
        #expect(try rawTags(of: file).isEmpty)

        #expect(await stamp(file, uploaded))
        #expect(await compositor.stampBatch(fileURLs: [file], with: pending, configuration: disabled).allSucceeded)
        #expect(try rawTags(of: file).isEmpty)
    }

    @Test("Sigue reconociendo su etiqueta si el archivo se renombra")
    func renamedFileKeepsOwnership() async throws {
        defer { cleanUp() }
        let file = try makeFile("clip.txt")
        #expect(await stamp(file, uploaded))
        let renamed = root.appendingPathComponent("entrega final.txt")
        try FileManager.default.moveItem(at: file, to: renamed)

        #expect(await stamp(renamed, pending))
        #expect(try rawTags(of: renamed) == ["Pendiente\n7"])
    }

    @Test("Etiqueta carpetas, destinos de enlaces simbólicos y archivos con solo un color antiguo")
    func tagsFoldersSymlinksAndLegacyLabels() async throws {
        defer { cleanUp() }
        let folder = root.appendingPathComponent("Proyecto", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(await stamp(folder, uploaded))
        #expect(try rawTags(of: folder) == ["Subido\n2"])

        let target = try makeFile("destino.txt")
        let link = root.appendingPathComponent("enlace.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(await stamp(link, uploaded))
        #expect(try rawTags(of: target) == ["Subido\n2"])

        let legacy = try makeFile("antiguo.txt")
        try (legacy as NSURL).setResourceValue(6, forKey: .labelNumberKey)
        #expect(await stamp(legacy, uploaded))
        let tags = try rawTags(of: legacy)
        #expect(tags.count == 2 && tags[0].hasSuffix("\n6") && tags[1] == "Subido\n2")
    }

    @Test("Una configuración guardada antes de esta función activa las etiquetas")
    func legacyConfigurationEnablesTags() throws {
        let decoded = try JSONDecoder().decode(StampConfiguration.self, from: Data(#"{"canvasSize": 512}"#.utf8))
        #expect(decoded.addFinderTag)
    }

    // MARK: - Utilidades

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    private func stamp(_ url: URL, _ sticker: StickerItem) async -> Bool {
        await compositor.stampBatch(fileURLs: [url], with: sticker, configuration: config).allSucceeded
    }

    private func makeFile(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try name.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func setTags(_ tags: [String], on url: URL) throws {
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    /// Etiquetas tal como las guarda macOS, sin el tercer campo interno.
    private func rawTags(of url: URL) throws -> [String] {
        guard let data = try ExtendedAttribute.read("com.apple.metadata:_kMDItemUserTags", atPath: url.path) else { return [] }
        let entries = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String])
        return entries.map { $0.components(separatedBy: "\n").prefix(2).joined(separator: "\n") }
    }
}
