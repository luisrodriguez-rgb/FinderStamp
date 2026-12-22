import AppKit
import FinderStampCore
import Foundation
import Observation
import UniformTypeIdentifiers

public enum StickerLibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "Todos"
    case badges = "Etiquetas"
    case custom = "Imágenes"

    public var id: String { rawValue }
}

/// Estado principal de la interfaz de FinderStamp (`@Observable`, macOS 14+).
@Observable
@MainActor
public final class StampStudioViewModel {
    // MARK: - Selection State
    public var selectedItems: [FinderTargetItem] = []
    public var previewItemIndex: Int = 0
    public var isReadingFinderSelection: Bool = false
    public var automationPermission: FinderAutomationPermission = .notDetermined

    // MARK: - Sticker Library State
    public var stickers: [StickerItem] = []
    public var selectedStickerID: UUID?
    public var libraryFilter: StickerLibraryFilter = .all
    public var searchQuery: String = ""

    // MARK: - Stamp Configuration
    public var configuration: StampConfiguration = StampConfiguration() {
        didSet {
            persistState()
            schedulePreviewRefresh()
        }
    }

    // MARK: - Preview & Thumbnail Cache
    public var previewImage: NSImage?
    public var isGeneratingPreview: Bool = false
    public private(set) var preloadedThumbnails: [UUID: NSImage] = [:]

    // MARK: - Batch Operation & Feedback State
    public var isProcessingBatch: Bool = false
    public var batchProgress: BatchProgress?
    public var statusMessage: String?
    public var errorMessage: String?
    /// Íconos previos a la última operación; permiten deshacerla con exactitud.
    private var undoSnapshots: [IconSnapshot] = []
    public var canUndo: Bool { !undoSnapshots.isEmpty && !isProcessingBatch }

    // MARK: - UX Preferences, Permissions & Live Sync
    public var closePanelAfterStamp: Bool {
        didSet {
            UserDefaults.standard.set(closePanelAfterStamp, forKey: Self.closePanelAfterStampKey)
        }
    }
    public var singleClickStampsImmediately: Bool {
        didSet {
            UserDefaults.standard.set(singleClickStampsImmediately, forKey: Self.singleClickStampsKey)
        }
    }
    public var isAutoSyncEnabled: Bool = true
    public var isRequestingPermissions: Bool = false
    public var isShowingBadgeCreator: Bool = false

    // MARK: - Dependencies & Assets
    public let store: StickerLibraryStore
    public let compositor: IconCompositor
    public let selectionReader: FinderSelectionReader
    public let appLogoImage: NSImage

    private static let closePanelAfterStampKey = "FinderStamp.closePanelAfterStamp"
    private static let singleClickStampsKey = "FinderStamp.singleClickStampsImmediately"
    private var previewTask: Task<Void, Never>?
    private var preloadingTask: Task<Void, Never>?
    private var permissionPollTask: Task<Void, Never>?
    private var liveWatcherTask: Task<Void, Never>?
    private var lastManualTargetLoadDate: Date?
    private var lastObservedFinderPaths: [String] = []

    public init(
        store: StickerLibraryStore = StickerLibraryStore(),
        compositor: IconCompositor? = nil,
        selectionReader: FinderSelectionReader = FinderSelectionReader()
    ) {
        self.store = store
        self.compositor = compositor ?? IconCompositor(store: store)
        self.selectionReader = selectionReader
        self.closePanelAfterStamp = UserDefaults.standard.bool(forKey: Self.closePanelAfterStampKey)
        self.singleClickStampsImmediately = UserDefaults.standard.bool(forKey: Self.singleClickStampsKey)
        self.appLogoImage = store.appLogoURL().flatMap { NSImage(contentsOf: $0) }
            ?? NSApp?.applicationIconImage
            ?? NSImage()

        let persisted = store.loadState()
        self.stickers = persisted.stickers
        self.configuration = persisted.configuration
        self.selectedStickerID = persisted.lastUsedStickerID ?? persisted.stickers.first?.id
        self.automationPermission = selectionReader.checkAutomationPermission(askUserIfNeeded: false)

        preloadStickerThumbnails()
    }

    // MARK: - Computed Helpers

    public var selectedSticker: StickerItem? {
        guard let id = selectedStickerID else { return stickers.first }
        return stickers.first(where: { $0.id == id }) ?? stickers.first
    }

    public var activePreviewItem: FinderTargetItem? {
        guard !selectedItems.isEmpty else { return nil }
        let safeIndex = max(0, min(previewItemIndex, selectedItems.count - 1))
        return selectedItems[safeIndex]
    }

    public var filteredStickers: [StickerItem] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return stickers.filter { item in
            let matchesTab: Bool = switch libraryFilter {
            case .all: true
            case .badges: item.isBadge
            case .custom: item.isImage
            }
            guard matchesTab else { return false }
            if query.isEmpty { return true }
            return item.name.lowercased().contains(query) || item.category.lowercased().contains(query)
        }
    }

    public var canApply: Bool {
        !selectedItems.isEmpty && selectedSticker != nil && !isProcessingBatch
    }

    public var canRestore: Bool {
        !selectedItems.isEmpty && !isProcessingBatch
    }

    // MARK: - Permissions (1-Click Flow)

    /// Solicita todos los permisos necesarios en un solo flujo (Automatización Finder + acceso a carpetas)
    /// y oculta la tarjeta automáticamente en cuanto se otorgan.
    public func requestAllPermissions() async {
        guard !isRequestingPermissions else { return }
        isRequestingPermissions = true
        errorMessage = nil
        defer { isRequestingPermissions = false }

        let status = await selectionReader.requestAutomationPermission()
        await selectionReader.probeUserFolderPermissions()
        automationPermission = status

        if status == .granted {
            permissionPollTask?.cancel()
            await refreshFinderSelection()
        } else if status == .denied {
            selectionReader.openAutomationSettings()
            startPermissionWatcher()
        }
    }

    private func startPermissionWatcher() {
        permissionPollTask?.cancel()
        permissionPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled, let self else { break }

                let updated = self.selectionReader.checkAutomationPermission(askUserIfNeeded: false)
                if updated == .granted {
                    self.automationPermission = .granted
                    self.errorMessage = nil
                    await self.refreshFinderSelection()
                    break
                }
            }
        }
    }

    // MARK: - Live Finder Auto-Sync (Only While Visible)

    public func startLiveSelectionWatcher() {
        liveWatcherTask?.cancel()
        liveWatcherTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, let self else { break }
                guard self.isAutoSyncEnabled,
                      self.automationPermission == .granted,
                      !self.isProcessingBatch else {
                    continue
                }

                do {
                    let urls = try await self.selectionReader.readSelectedURLs()
                    guard !Task.isCancelled else { break }

                    self.applyObservedFinderSelection(urls)
                } catch FinderSelectionError.automationPermissionDenied {
                    self.automationPermission = .denied
                    self.errorMessage = nil
                } catch {
                    // Ignora errores transitorios durante el sondeo en vivo
                }
            }
        }
    }

    /// Sigue la selección del Finder, salvo que haya un lote cargado a mano: ese solo cambia
    /// cuando el usuario lo limpia o pide refrescar (`⌘R`).
    func applyObservedFinderSelection(_ urls: [URL]) {
        let newPaths = urls.map { $0.standardizedFileURL.path }
        guard newPaths != lastObservedFinderPaths else { return }
        lastObservedFinderPaths = newPaths

        if lastManualTargetLoadDate != nil && !selectedItems.isEmpty { return }

        selectedItems = urls.map { FinderTargetItem(url: $0) }
        previewItemIndex = 0
        errorMessage = nil
        if urls.isEmpty {
            previewImage = nil
            statusMessage = nil
        } else {
            lastManualTargetLoadDate = nil
            statusMessage = "\(urls.count) elemento(s) seleccionado(s) en Finder."
            schedulePreviewRefresh(immediate: true)
        }
    }

    public func stopLiveSelectionWatcher() {
        liveWatcherTask?.cancel()
        liveWatcherTask = nil
        permissionPollTask?.cancel()
        permissionPollTask = nil
    }

    // MARK: - Finder Selection & Handoff

    /// Refresca la selección del Finder automáticamente al abrir la vista, respetando selecciones manuales acumuladas.
    public func refreshFinderSelectionIfAppropriate() async {
        if lastManualTargetLoadDate != nil && !selectedItems.isEmpty {
            schedulePreviewRefresh(immediate: true)
            return
        }
        await refreshFinderSelection()
    }

    /// Lee la selección actual de la ventana activa del Finder.
    public func refreshFinderSelection() async {
        isReadingFinderSelection = true
        errorMessage = nil
        let manualLoadBeforeReading = lastManualTargetLoadDate
        defer { isReadingFinderSelection = false }

        do {
            let items = try await selectionReader.readSelectedItems()
            automationPermission = .granted
            // Si el usuario cargó un lote a mano mientras esperábamos al Finder, gana su lote.
            guard lastManualTargetLoadDate == manualLoadBeforeReading else { return }
            lastObservedFinderPaths = items.map { $0.url.standardizedFileURL.path }
            lastManualTargetLoadDate = nil
            selectedItems = items
            previewItemIndex = 0
            if items.isEmpty {
                statusMessage = nil
                previewImage = nil
            } else {
                statusMessage = "\(items.count) elemento(s) listo(s) desde Finder."
                schedulePreviewRefresh(immediate: true)
            }
        } catch let error as FinderSelectionError {
            if case .automationPermissionDenied = error {
                automationPermission = .denied
                errorMessage = nil
            } else {
                errorMessage = error.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Abre un selector nativo de archivos/carpetas cuando el usuario prefiere elegirlos manualmente.
    public func pickFilesViaOpenPanel(append: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = append ? "Añadir videos o carpetas al lote" : "Elegir videos, archivos o carpetas"
        panel.message = "Mantén ⌘ o ⇧ para seleccionar varias carpetas o videos a la vez."
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        if append && !selectedItems.isEmpty {
            appendTargetURLs(panel.urls, sourceLabel: "selector de archivos")
        } else {
            setTargetURLs(panel.urls, sourceLabel: "selector de archivos")
        }
    }

    /// Añade archivos o carpetas a la selección actual sin duplicados ni sobrescribir el lote existente.
    public func appendTargetURLs(_ urls: [URL], sourceLabel: String = "arrastrar y soltar") {
        var existingPaths = Set(selectedItems.map { $0.url.standardizedFileURL.path })
        var addedCount = 0

        for url in urls {
            let standardized = url.standardizedFileURL
            guard FileManager.default.fileExists(atPath: standardized.path),
                  existingPaths.insert(standardized.path).inserted else {
                continue
            }
            selectedItems.append(FinderTargetItem(url: standardized))
            addedCount += 1
        }

        lastManualTargetLoadDate = Date()
        errorMessage = nil

        if addedCount > 0 {
            if previewImage == nil {
                previewItemIndex = 0
                schedulePreviewRefresh(immediate: true)
            }
            statusMessage = "\(selectedItems.count) elemento(s) en el lote (\(sourceLabel))."
        } else if !selectedItems.isEmpty {
            statusMessage = "\(selectedItems.count) elemento(s) ya incluidos en el lote."
        }
    }

    /// Elimina un elemento individual del lote actual.
    public func removeTargetItem(_ item: FinderTargetItem) {
        selectedItems.removeAll { $0.id == item.id }
        if selectedItems.isEmpty {
            previewItemIndex = 0
            previewImage = nil
            lastManualTargetLoadDate = nil
            statusMessage = nil
        } else {
            previewItemIndex = max(0, min(previewItemIndex, selectedItems.count - 1))
            schedulePreviewRefresh(immediate: true)
            statusMessage = "\(selectedItems.count) elemento(s) en el lote."
        }
    }

    /// Limpia todos los elementos cargados manualmente en el lote actual.
    public func clearTargetItems() {
        selectedItems = []
        previewItemIndex = 0
        previewImage = nil
        lastManualTargetLoadDate = Date()
        statusMessage = nil
    }

    /// Restablece rotación y desplazamiento fino del sticker a su posición anclada limpia.
    public func resetPlacementAdjustments() {
        configuration.rotationDegrees = 0
        configuration.offsetX = 0
        configuration.offsetY = 0
    }

    /// Muestra y selecciona en el Finder los archivos actualmente cargados.
    public func revealSelectedInFinder() {
        let urls = selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Reemplaza la selección manualmente (desde drag & drop, panel de archivos o Finder Sync Extension).
    public func setTargetURLs(_ urls: [URL], sourceLabel: String = "Finder") {
        let validItems = urls
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { FinderTargetItem(url: $0) }
        if sourceLabel != "Finder" {
            lastManualTargetLoadDate = Date()
        }
        selectedItems = validItems
        previewItemIndex = 0
        errorMessage = nil

        if validItems.isEmpty {
            previewImage = nil
            statusMessage = "No se encontraron archivos válidos."
        } else {
            statusMessage = "\(validItems.count) elemento(s) cargado(s) desde \(sourceLabel)."
            schedulePreviewRefresh(immediate: true)
        }
    }

    /// Procesa una solicitud proveniente de la Finder Sync Extension (vía App Group + URL Scheme).
    public func handleFinderSyncHandoff(_ handoff: SelectionHandoff) async {
        // Espera al lote en curso para no perder la solicitud ni mezclar ambos.
        while isProcessingBatch {
            try? await Task.sleep(for: .milliseconds(50))
        }
        setTargetURLs(handoff.urls, sourceLabel: "menú contextual del Finder")
        switch handoff.action {
        case .openSelector:
            break
        case .applyLastSticker:
            await applySelectedStickerToBatch()
        case .restoreOriginal:
            await restoreOriginalForBatch()
        }
    }

    public func cyclePreviewItem(delta: Int) {
        guard !selectedItems.isEmpty else { return }
        let count = selectedItems.count
        previewItemIndex = (previewItemIndex + delta + count) % count
        schedulePreviewRefresh(immediate: true)
    }

    // MARK: - Live Preview

    public func selectSticker(_ sticker: StickerItem) {
        selectedStickerID = sticker.id
        persistState()
        schedulePreviewRefresh(immediate: true)
    }

    /// Selecciona un sticker visible por su posición (para atajos `⌘1`–`⌘6`).
    public func selectStickerAtShortcutIndex(_ index: Int) {
        let visible = filteredStickers
        guard index >= 0, index < visible.count else { return }
        selectSticker(visible[index])
    }

    /// Selecciona el sticker y lo estampa inmediatamente sobre el lote actual (doble clic).
    @discardableResult
    public func stampImmediately(_ sticker: StickerItem) async -> Bool {
        guard !isProcessingBatch else { return false }
        selectSticker(sticker)
        return await applySelectedStickerToBatch()
    }

    public func schedulePreviewRefresh(immediate: Bool = false) {
        previewTask?.cancel()

        guard let item = activePreviewItem, let sticker = selectedSticker else {
            previewImage = nil
            isGeneratingPreview = false
            return
        }

        let config = configuration
        let compositor = self.compositor

        previewTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(70))
            }
            guard !Task.isCancelled else { return }

            isGeneratingPreview = true
            defer { isGeneratingPreview = false }

            // Para la vista previa en vivo usamos 512px (instantáneo incluso en videos 4K).
            var previewConfig = config
            previewConfig.canvasSize = 512

            do {
                let cgImage = try await compositor.composePreview(
                    for: item.url,
                    sticker: sticker,
                    configuration: previewConfig
                )
                guard !Task.isCancelled else { return }
                previewImage = NSImage(
                    cgImage: cgImage,
                    size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2)
                )
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Sticker Thumbnail Cache (Off-Main-Thread Preloading)

    /// Lectura O(1) en memoria: nunca renderiza ni muta estado durante el ciclo `View.body`.
    public func thumbnail(for sticker: StickerItem) -> NSImage? {
        preloadedThumbnails[sticker.id]
    }

    /// Pre-renderiza las miniaturas de todos los stickers en segundo plano para respuesta táctil en 0ms.
    public func preloadStickerThumbnails() {
        preloadingTask?.cancel()
        let items = stickers
        let compositor = self.compositor

        preloadingTask = Task { [weak self] in
            let renderedPairs: [(UUID, CGImage)] = await Task.detached(priority: .userInitiated) {
                items.compactMap { sticker in
                    guard !Task.isCancelled,
                          let cgImage = try? compositor.renderStickerThumbnail(sticker, pixelSize: 220) else {
                        return nil
                    }
                    return (sticker.id, cgImage)
                }
            }.value

            guard !Task.isCancelled, let self else { return }
            var map: [UUID: NSImage] = [:]
            map.reserveCapacity(renderedPairs.count)
            for (id, cgImage) in renderedPairs {
                map[id] = NSImage(
                    cgImage: cgImage,
                    size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2)
                )
            }
            self.preloadedThumbnails = map
        }
    }

    // MARK: - Batch Apply & Restore

    @discardableResult
    public func applySelectedStickerToBatch() async -> Bool {
        guard canApply, let sticker = selectedSticker else { return false }
        isProcessingBatch = true
        errorMessage = nil
        batchProgress = BatchProgress(completed: 0, total: selectedItems.count, currentFileName: "")
        defer {
            isProcessingBatch = false
            batchProgress = nil
        }

        let urls = selectedItems.map(\.url)
        let summary = await compositor.stampBatch(
            fileURLs: urls,
            with: sticker,
            configuration: configuration
        ) { [weak self] progress in
            Task { @MainActor in
                self?.batchProgress = progress
            }
        }

        recordUndo(from: summary)

        if summary.allSucceeded {
            let elapsed = String(format: "%.2f", summary.duration)
            statusMessage = "Estampado '\(sticker.name)' en \(summary.succeededCount) elemento(s) (\(elapsed)s)."
        } else {
            let firstError = summary.results.first(where: { !$0.succeeded })?.errorDescription ?? ""
            errorMessage = "Completados \(summary.succeededCount)/\(summary.results.count). \(firstError)"
        }
        persistState()
        return summary.allSucceeded
    }

    private func recordUndo(from summary: BatchStampSummary) {
        let snapshots = summary.results.compactMap(\.previousIcon)
        if !snapshots.isEmpty {
            undoSnapshots = snapshots
        }
    }

    /// Revierte la última operación (estampar o restaurar) devolviendo los íconos que había antes.
    public func undoLastOperation() async {
        guard canUndo else { return }
        let snapshots = undoSnapshots
        isProcessingBatch = true
        errorMessage = nil
        batchProgress = BatchProgress(completed: 0, total: snapshots.count, currentFileName: "")
        defer {
            isProcessingBatch = false
            batchProgress = nil
        }

        let summary = await compositor.undoBatch(snapshots) { [weak self] progress in
            Task { @MainActor in
                self?.batchProgress = progress
            }
        }

        // Conserva solo lo que no se pudo revertir, para poder reintentarlo.
        undoSnapshots = zip(snapshots, summary.results).filter { !$0.1.succeeded }.map(\.0)
        if summary.allSucceeded {
            statusMessage = "Se deshizo el último cambio en \(summary.succeededCount) elemento(s)."
            schedulePreviewRefresh(immediate: true)
        } else {
            let firstError = summary.results.first(where: { !$0.succeeded })?.errorDescription ?? ""
            errorMessage = "Deshechos \(summary.succeededCount)/\(summary.results.count). \(firstError)"
        }
    }

    public func restoreOriginalForBatch() async {
        guard canRestore else { return }
        isProcessingBatch = true
        errorMessage = nil
        batchProgress = BatchProgress(completed: 0, total: selectedItems.count, currentFileName: "")
        defer {
            isProcessingBatch = false
            batchProgress = nil
        }

        let urls = selectedItems.map(\.url)
        let summary = await compositor.restoreBatch(fileURLs: urls) { [weak self] progress in
            Task { @MainActor in
                self?.batchProgress = progress
            }
        }

        recordUndo(from: summary)

        if summary.allSucceeded {
            statusMessage = "Ícono original restaurado en \(summary.succeededCount) elemento(s)."
            schedulePreviewRefresh(immediate: true)
        } else {
            let firstError = summary.results.first(where: { !$0.succeeded })?.errorDescription ?? ""
            errorMessage = "Restaurados \(summary.succeededCount)/\(summary.results.count). \(firstError)"
        }
    }

    // MARK: - Library Management (Import PNG/SVG, Badges, Nano Banana 3)

    public func importStickersViaOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Importar Stickers (PNG / SVG)"
        panel.message = "Selecciona imágenes PNG, SVG, WebP o TIFF con fondo transparente."
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .svg, .webP, .tiff, .pdf]

        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task {
            await importStickerFiles(urls)
        }
    }

    public func importStickerFiles(_ urls: [URL]) async {
        var importedCount = 0
        var lastImported: StickerItem?

        for url in urls {
            do {
                let item = try await store.importSticker(from: url)
                stickers.insert(item, at: 0)
                lastImported = item
                importedCount += 1
            } catch {
                errorMessage = error.localizedDescription
            }
        }

        if let lastImported {
            selectedStickerID = lastImported.id
            persistState()
            preloadStickerThumbnails()
            schedulePreviewRefresh(immediate: true)
            statusMessage = importedCount == 1
                ? "Sticker '\(lastImported.name)' importado."
                : "\(importedCount) stickers importados."
        }
    }

    public func addCustomBadge(name: String, style: BadgeStyle) {
        let item = StickerItem(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? style.text : name,
            category: "Mis Etiquetas",
            kind: .badge(style)
        )
        stickers.insert(item, at: 0)
        selectedStickerID = item.id
        persistState()
        preloadStickerThumbnails()
        schedulePreviewRefresh(immediate: true)
        statusMessage = "Etiqueta '\(item.name)' creada."
    }

    public func deleteSticker(_ sticker: StickerItem) {
        store.deleteFiles(for: sticker)
        preloadedThumbnails.removeValue(forKey: sticker.id)
        stickers.removeAll(where: { $0.id == sticker.id })
        if selectedStickerID == sticker.id {
            selectedStickerID = stickers.first?.id
        }
        persistState()
        schedulePreviewRefresh(immediate: true)
    }

    private func persistState() {
        let state = PersistedLibraryState(
            stickers: stickers,
            configuration: configuration,
            lastUsedStickerID: selectedStickerID
        )
        try? store.saveState(state)
    }
}
