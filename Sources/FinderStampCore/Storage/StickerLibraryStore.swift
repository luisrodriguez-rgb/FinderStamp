import Foundation
import UniformTypeIdentifiers

public enum StickerStoreError: LocalizedError, Sendable {
    case unsupportedImageFormat(String)
    case fileCopyFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedImageFormat(let ext):
            "Formato no soportado: .\(ext). Usa archivos PNG, SVG, WebP o TIFF con transparencia."
        case .fileCopyFailed(let reason):
            "No se pudo importar el sticker: \(reason)."
        }
    }
}

/// Estado persistido de la librería de stickers y configuración del usuario.
public struct PersistedLibraryState: Codable, Sendable {
    public var stickers: [StickerItem]
    public var configuration: StampConfiguration
    public var lastUsedStickerID: UUID?

    public init(
        stickers: [StickerItem],
        configuration: StampConfiguration = StampConfiguration(),
        lastUsedStickerID: UUID? = nil
    ) {
        self.stickers = stickers
        self.configuration = configuration
        self.lastUsedStickerID = lastUsedStickerID
    }
}

/// Lectura tolerante de `library.json`: conserva cada parte válida y descarta solo lo ilegible.
private struct RecoverableLibraryState: Decodable {
    let stickers: [StickerItem]
    let configuration: StampConfiguration?
    let lastUsedStickerID: UUID?

    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case stickers, configuration, lastUsedStickerID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stickers = try container.decode([Lossy<StickerItem>].self, forKey: .stickers).compactMap(\.value)
        configuration = try? container.decode(StampConfiguration.self, forKey: .configuration)
        lastUsedStickerID = try? container.decode(UUID.self, forKey: .lastUsedStickerID)
    }
}

/// Persistencia en `Application Support/FinderStamp` (Codable) + canal compartido App Group
/// para comunicarse con la Finder Sync Extension.
public final class StickerLibraryStore: Sendable {
    public let baseDirectoryURL: URL
    public let stickersDirectoryURL: URL
    public let sharedContainerURL: URL

    private let libraryFileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public static let supportedImportExtensions: Set<String> = [
        "png", "svg", "webp", "tif", "tiff", "heic", "pdf"
    ]

    public init(
        baseDirectoryURL: URL = AppGroupConfig.applicationSupportURL,
        sharedContainerURL: URL = AppGroupConfig.sharedContainerURL
    ) {
        self.baseDirectoryURL = baseDirectoryURL
        self.stickersDirectoryURL = baseDirectoryURL.appendingPathComponent("Stickers", isDirectory: true)
        self.sharedContainerURL = sharedContainerURL
        self.libraryFileURL = baseDirectoryURL.appendingPathComponent("library.json")

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        ensureDirectoriesExist()
    }

    private func ensureDirectoriesExist() {
        let fm = FileManager.default
        try? fm.createDirectory(at: baseDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: stickersDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: sharedContainerURL, withIntermediateDirectories: true)
    }

    // MARK: - Library Persistence (Application Support)

    public func loadState() -> PersistedLibraryState {
        ensureDirectoriesExist()
        let data = try? Data(contentsOf: libraryFileURL)
        if let data, let decoded = try? decoder.decode(PersistedLibraryState.self, from: data) {
            return decoded
        }

        // Nunca sobrescribimos una librería que no entendemos: primero se aparta una copia intacta.
        if FileManager.default.fileExists(atPath: libraryFileURL.path) {
            preserveUnreadableLibrary()
        }

        let recovered = data.flatMap { try? decoder.decode(RecoverableLibraryState.self, from: $0) }
        let state = PersistedLibraryState(
            stickers: recovered?.stickers ?? Self.defaultStickers(),
            configuration: recovered?.configuration ?? StampConfiguration(),
            lastUsedStickerID: recovered?.lastUsedStickerID
        )
        try? saveState(state)
        return state
    }

    private func preserveUnreadableLibrary() {
        let backupURL = baseDirectoryURL.appendingPathComponent("library-respaldo-\(UUID().uuidString).json")
        do {
            try FileManager.default.moveItem(at: libraryFileURL, to: backupURL)
            NSLog("FinderStamp: library.json tenía datos no válidos; copia intacta en %@", backupURL.path)
        } catch {
            NSLog("FinderStamp: no se pudo respaldar library.json: %@", error.localizedDescription)
        }
    }

    public func saveState(_ state: PersistedLibraryState) throws {
        ensureDirectoriesExist()
        let data = try encoder.encode(state)
        try data.write(to: libraryFileURL, options: [.atomic])
    }

    /// Devuelve la URL del logo principal (`app-icon.png`) incluido en el bundle.
    public func appLogoURL() -> URL? {
        findBundledPNG(named: "app-icon")
    }

    /// Devuelve la URL lista para renderizar (sticker incluido en el bundle, PNG rasterizado si es SVG, o archivo original).
    public func resolvedImageURL(for sticker: StickerItem) -> URL? {
        switch sticker.kind {
        case .badge:
            return nil
        case .bundledImage(let resourceName):
            return findBundledPNG(named: resourceName)
        case .image(let original, let rasterized):
            if let rasterized {
                let cachedURL = stickersDirectoryURL.appendingPathComponent(rasterized)
                if FileManager.default.fileExists(atPath: cachedURL.path) {
                    return cachedURL
                }
            }
            let originalURL = stickersDirectoryURL.appendingPathComponent(original)
            return FileManager.default.fileExists(atPath: originalURL.path) ? originalURL : nil
        }
    }

    private func findBundledPNG(named resourceName: String) -> URL? {
        func findPNG(in bundle: Bundle) -> URL? {
            bundle.url(forResource: resourceName, withExtension: "png")
                ?? bundle.url(forResource: resourceName, withExtension: "png", subdirectory: "BundledStickers")
        }

        if let resourceBundleURL = Bundle.main.resourceURL?
            .appendingPathComponent("FinderStamp_FinderStampCore.bundle"),
           let resourceBundle = Bundle(url: resourceBundleURL),
           let url = findPNG(in: resourceBundle) {
            return url
        }

        if let url = findPNG(in: Bundle.main) {
            return url
        }

        #if SWIFT_PACKAGE
        return findPNG(in: Bundle.module)
        #else
        return findPNG(in: Bundle(for: StickerLibraryStore.self))
        #endif
    }

    /// Importa un archivo PNG/SVG/WebP/TIFF a `Application Support/FinderStamp/Stickers/`.
    /// Si es SVG, además lo rasteriza automáticamente a PNG transparente de 1024×1024 para composiciones instantáneas.
    public func importSticker(
        from sourceURL: URL,
        name: String? = nil,
        category: String = "Mis Stickers"
    ) async throws -> StickerItem {
        ensureDirectoriesExist()

        let ext = sourceURL.pathExtension.lowercased()
        guard Self.supportedImportExtensions.contains(ext) else {
            throw StickerStoreError.unsupportedImageFormat(ext)
        }

        let stickerID = UUID()
        let originalFilename = "\(stickerID.uuidString).\(ext)"
        let destinationURL = stickersDirectoryURL.appendingPathComponent(originalFilename)

        let accessGranted = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessGranted { sourceURL.stopAccessingSecurityScopedResource() }
        }

        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            throw StickerStoreError.fileCopyFailed(error.localizedDescription)
        }

        var rasterizedFilename: String? = nil
        if ext == "svg" {
            let rasterizer = await MainActor.run { SVGRasterizer() }
            let cgImage = try await rasterizer.rasterize(svgURL: destinationURL, pixelSize: 1024)
            let pngData = try SVGRasterizer.encodePNG(cgImage)
            let pngName = "\(stickerID.uuidString)-raster.png"
            let pngURL = stickersDirectoryURL.appendingPathComponent(pngName)
            try pngData.write(to: pngURL, options: [.atomic])
            rasterizedFilename = pngName
        }

        let cleanName = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? sourceURL.deletingPathExtension().lastPathComponent

        return StickerItem(
            id: stickerID,
            name: cleanName,
            category: category,
            kind: .image(originalFilename: originalFilename, rasterizedFilename: rasterizedFilename)
        )
    }

    /// Elimina los archivos asociados en disco cuando el usuario borra un sticker personalizado.
    public func deleteFiles(for sticker: StickerItem) {
        guard case .image(let original, let rasterized) = sticker.kind else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: stickersDirectoryURL.appendingPathComponent(original))
        if let rasterized {
            try? fm.removeItem(at: stickersDirectoryURL.appendingPathComponent(rasterized))
        }
    }

    // MARK: - App Group IPC (Finder Sync Extension <-> Main App)

    private var handoffFileURL: URL {
        sharedContainerURL.appendingPathComponent(AppGroupConfig.Files.handoffFileName)
    }

    private var dynamicBadgesFileURL: URL {
        sharedContainerURL.appendingPathComponent(AppGroupConfig.Files.dynamicBadgesFileName)
    }

    private var monitoredFoldersFileURL: URL {
        sharedContainerURL.appendingPathComponent(AppGroupConfig.Files.monitoredFoldersFileName)
    }

    public func writeHandoff(_ handoff: SelectionHandoff) throws {
        ensureDirectoriesExist()
        let data = try encoder.encode(handoff)
        try data.write(to: handoffFileURL, options: [.atomic])
    }

    public func readHandoff(clearAfterReading: Bool = true) -> SelectionHandoff? {
        guard let data = try? Data(contentsOf: handoffFileURL),
              let handoff = try? decoder.decode(SelectionHandoff.self, from: data) else {
            return nil
        }
        if clearAfterReading {
            try? FileManager.default.removeItem(at: handoffFileURL)
        }
        return handoff
    }

    /// Mapa de `[standardizedPath: badgeIdentifier]` leído por `FIFinderSync` para badges dinámicos.
    public func loadDynamicBadges() -> [String: String] {
        guard let data = try? Data(contentsOf: dynamicBadgesFileURL),
              let map = try? decoder.decode([String: String].self, from: data) else {
            return [:]
        }
        return map
    }

    public func setDynamicBadge(_ badgeID: String?, for urls: [URL]) {
        ensureDirectoriesExist()
        var current = loadDynamicBadges()
        for url in urls {
            let key = url.standardizedFileURL.path
            if let badgeID {
                current[key] = badgeID
            } else {
                current.removeValue(forKey: key)
            }
        }
        if let data = try? encoder.encode(current) {
            try? data.write(to: dynamicBadgesFileURL, options: [.atomic])
        }
    }

    /// Carpetas monitoreadas por la Finder Sync Extension (por defecto Desktop, Downloads, Movies, Documents).
    public func loadMonitoredFolders() -> [URL] {
        if let data = try? Data(contentsOf: monitoredFoldersFileURL),
           let paths = try? decoder.decode([String].self, from: data),
           !paths.isEmpty {
            return paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Desktop", isDirectory: true),
            home.appendingPathComponent("Movies", isDirectory: true),
            home.appendingPathComponent("Downloads", isDirectory: true),
            home.appendingPathComponent("Documents", isDirectory: true)
        ].filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func saveMonitoredFolders(_ urls: [URL]) throws {
        ensureDirectoriesExist()
        let paths = urls.map { $0.standardizedFileURL.path }
        let data = try encoder.encode(paths)
        try data.write(to: monitoredFoldersFileURL, options: [.atomic])
    }

    // MARK: - Default Stickers (Starter Pack Nano Banana 3 + Etiquetas Vectoriales)

    public static func defaultStickers() -> [StickerItem] {
        [
            StickerItem(
                name: "Subido (Sticker)",
                category: "Pack Starter",
                kind: .bundledImage(resourceName: "sticker-subido"),
                finderSyncBadgeID: "uploaded"
            ),
            StickerItem(
                name: "Editando (Sticker)",
                category: "Pack Starter",
                kind: .bundledImage(resourceName: "sticker-editando"),
                finderSyncBadgeID: "editing"
            ),
            StickerItem(
                name: "Pendiente (Sticker)",
                category: "Pack Starter",
                kind: .bundledImage(resourceName: "sticker-pendiente"),
                finderSyncBadgeID: "pending"
            ),
            StickerItem(
                name: "Final 4K (Sticker)",
                category: "Pack Starter",
                kind: .bundledImage(resourceName: "sticker-final4k"),
                finderSyncBadgeID: "approved"
            ),
            StickerItem(
                name: "Subido",
                category: "Estados",
                kind: .badge(BadgeStyle(text: "SUBIDO", backgroundColor: .statusGreen)),
                finderSyncBadgeID: "uploaded"
            ),
            StickerItem(
                name: "Pendiente",
                category: "Estados",
                kind: .badge(BadgeStyle(text: "PENDIENTE", backgroundColor: .statusAmber)),
                finderSyncBadgeID: "pending"
            ),
            StickerItem(
                name: "Editando",
                category: "Estados",
                kind: .badge(BadgeStyle(text: "EDITANDO", backgroundColor: .statusBlue)),
                finderSyncBadgeID: "editing"
            ),
            StickerItem(
                name: "Revisión",
                category: "Estados",
                kind: .badge(BadgeStyle(text: "REVISIÓN", backgroundColor: .statusPurple)),
                finderSyncBadgeID: "review"
            ),
            StickerItem(
                name: "Aprobado",
                category: "Estados",
                kind: .badge(BadgeStyle(text: "APROBADO", backgroundColor: .statusTeal)),
                finderSyncBadgeID: "approved"
            ),
            StickerItem(
                name: "Urgente",
                category: "Estados",
                kind: .badge(BadgeStyle(text: "URGENTE", backgroundColor: .statusRed)),
                finderSyncBadgeID: "urgent"
            )
        ]
    }
}
