import Cocoa
import FinderStampCore
import FinderSync
import os

/// Finder Sync Extension de FinderStamp (`FIFinderSync`).
///
/// Responsabilidades:
/// 1. Añade acciones directas en el menú contextual del Finder (clic derecho sobre videos,
///    archivos o carpetas):
///    - *"Estampar Sticker..."* (abre la ventana flotante de FinderStamp apuntando a la selección)
///    - *"Aplicar último sticker"*
///    - *"Restaurar ícono original"*
/// 2. Opcionalmente muestra badges dinámicos de estado (`uploaded`, `pending`, `editing`, etc.)
///    sobre archivos dentro de las carpetas monitoreadas usando el App Group compartido.
///
/// Nota arquitectónica: Las extensiones `FIFinderSync` corren obligatoriamente dentro de
/// App Sandbox (`com.apple.security.app-sandbox = true`). Por eso la extensión serializa las
/// rutas seleccionadas en el App Group compartido (`pending-selection.json`) y despierta a la
/// app principal mediante el esquema `finderstamp://` + `DistributedNotificationCenter`, donde
/// `IconCompositor` ejecuta el renderizado CoreGraphics y `NSWorkspace.setIcon`.
final class FinderSync: FIFinderSync, @unchecked Sendable {
    private let store = StickerLibraryStore()
    private let badgeMapLock = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    private var badgeObserver: NSObjectProtocol?

    override init() {
        super.init()

        // 1. Configurar carpetas monitoreadas (por defecto Desktop, Movies, Downloads, Documents).
        let folders = store.loadMonitoredFolders()
        FIFinderSyncController.default().directoryURLs = Set(folders)

        // 2. Registrar badges dinámicos de estado (renderizados con SF Symbols tintados).
        registerDynamicStatusBadges()
        reloadBadgeMap()

        // 3. Escuchar cambios desde la app principal para refrescar badges al instante.
        badgeObserver = DistributedNotificationCenter.default().addObserver(
            forName: AppGroupConfig.badgesDidChangeNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadAndRefreshVisibleBadges()
        }
    }

    deinit {
        if let badgeObserver {
            DistributedNotificationCenter.default().removeObserver(badgeObserver)
        }
    }

    // MARK: - Dynamic Finder Sync Badges

    override func beginObservingDirectory(at url: URL) {
        reloadBadgeMap()
    }

    override func requestBadgeIdentifier(for url: URL) {
        let key = url.standardizedFileURL.path
        let badgeID = badgeMapLock.withLock { $0[key] ?? "" }
        FIFinderSyncController.default().setBadgeIdentifier(badgeID, for: url)
    }

    // MARK: - Contextual Menu (Clic derecho en Finder)

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        switch menuKind {
        case .contextualMenuForItems, .contextualMenuForContainer, .toolbarItemMenu:
            break
        default:
            return nil
        }

        let menu = NSMenu(title: "FinderStamp")

        let stampItem = NSMenuItem(
            title: "Estampar Sticker...",
            action: #selector(openSelectorForSelection(_:)),
            keyEquivalent: ""
        )
        stampItem.image = NSImage(systemSymbolName: "seal.fill", accessibilityDescription: "FinderStamp")
        menu.addItem(stampItem)

        let quickApplyItem = NSMenuItem(
            title: "Aplicar último sticker",
            action: #selector(applyLastStickerToSelection(_:)),
            keyEquivalent: ""
        )
        quickApplyItem.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Aplicar rápido")
        menu.addItem(quickApplyItem)

        let restoreItem = NSMenuItem(
            title: "Restaurar ícono original",
            action: #selector(restoreOriginalForSelection(_:)),
            keyEquivalent: ""
        )
        restoreItem.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "Restaurar")
        menu.addItem(restoreItem)

        return menu
    }

    // MARK: - Menu Actions

    @objc private func openSelectorForSelection(_ sender: AnyObject?) {
        dispatchToMainApp(action: .openSelector)
    }

    @objc private func applyLastStickerToSelection(_ sender: AnyObject?) {
        dispatchToMainApp(action: .applyLastSticker)
    }

    @objc private func restoreOriginalForSelection(_ sender: AnyObject?) {
        dispatchToMainApp(action: .restoreOriginal)
    }

    private func dispatchToMainApp(action: FinderSyncAction) {
        let controller = FIFinderSyncController.default()
        var urls = controller.selectedItemURLs() ?? []
        if urls.isEmpty, let targeted = controller.targetedURL() {
            urls = [targeted]
        }
        guard !urls.isEmpty else { return }

        let handoff = SelectionHandoff(
            action: action,
            filePaths: urls.map { $0.standardizedFileURL.path }
        )

        do {
            try store.writeHandoff(handoff)
        } catch {
            NSLog("FinderStampFinderSync: error escribiendo handoff en App Group: %@", error.localizedDescription)
            return
        }

        // Notificación instantánea si la app principal ya está en ejecución.
        DistributedNotificationCenter.default().postNotificationName(
            AppGroupConfig.handoffNotificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )

        // Abre o despierta la app principal mediante su esquema URL registrado (`finderstamp://`).
        if let url = AppGroupConfig.makeHandoffURL(action: action, requestID: handoff.requestID) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Badge Registration Helpers

    private func registerDynamicStatusBadges() {
        let controller = FIFinderSyncController.default()
        let definitions: [(id: String, label: String, symbol: String, color: NSColor)] = [
            ("uploaded", "Subido", "checkmark.circle.fill", .systemGreen),
            ("pending", "Pendiente", "clock.fill", .systemOrange),
            ("editing", "Editando", "scissors.circle.fill", .systemBlue),
            ("review", "Revisión", "eye.circle.fill", .systemPurple),
            ("approved", "Aprobado", "star.circle.fill", .systemTeal),
            ("urgent", "Urgente", "exclamationmark.circle.fill", .systemRed)
        ]

        for def in definitions {
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .bold)
                .applying(.init(paletteColors: [.white, def.color]))
            if let image = NSImage(systemSymbolName: def.symbol, accessibilityDescription: def.label)?
                .withSymbolConfiguration(config) {
                controller.setBadgeImage(image, label: def.label, forBadgeIdentifier: def.id)
            }
        }
    }

    private func reloadBadgeMap() {
        let loaded = store.loadDynamicBadges()
        badgeMapLock.withLock { $0 = loaded }
    }

    private func reloadAndRefreshVisibleBadges() {
        let updated = store.loadDynamicBadges()
        let affectedPaths = badgeMapLock.withLock { map -> Set<String> in
            let union = Set(map.keys).union(updated.keys)
            map = updated
            return union
        }

        let controller = FIFinderSyncController.default()
        for path in affectedPaths {
            let url = URL(fileURLWithPath: path)
            let badgeID = updated[path] ?? ""
            controller.setBadgeIdentifier(badgeID, for: url)
        }
    }
}
