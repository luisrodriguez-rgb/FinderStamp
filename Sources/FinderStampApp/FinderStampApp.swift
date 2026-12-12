import AppKit
import FinderStampCore
import SwiftUI

@main
struct FinderStampApp: App {
    @NSApplicationDelegateAdaptor(FinderStampAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("FinderStamp", systemImage: "seal.fill") {
            StampStudioView(
                viewModel: appDelegate.viewModel,
                onOpenFloatingPanel: {
                    appDelegate.openFloatingPanel()
                },
                onDetachToFloatingPanel: { screenTopLeft in
                    appDelegate.openFloatingPanel(at: screenTopLeft)
                }
            )
            .onOpenURL { url in
                appDelegate.handleIncomingURL(url)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class FinderStampAppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = StampStudioViewModel()
    private let panelController = FloatingPanelController()
    private let hotkeyManager = GlobalHotkeyManager()
    private var distributedObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 0. Registrar proveedor de Servicios de macOS (clic derecho -> Servicios -> Estampar con FinderStamp).
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()

        // 1. Atajo global ⌘⇧S para invocar el selector flotante sobre el Finder sin permiso de Accesibilidad.
        hotkeyManager.register { [weak self] in
            guard let self else { return }
            self.toggleFloatingPanelWithFreshSelection()
        }

        // 2. Canal rápido DistributedNotificationCenter desde la Finder Sync Extension.
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: AppGroupConfig.handoffNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.consumePendingFinderSyncHandoff()
            }
        }

        // 3. Mostrar el panel flotante inmediatamente al abrir la app para cero fricción inicial
        //    (permite arrancar solo en barra de menú pasando `--background`).
        if !CommandLine.arguments.contains("--background") {
            Task { @MainActor [weak self] in
                self?.openFloatingPanel()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregister()
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleIncomingURL(url)
        }
    }

    func openFloatingPanel(at screenTopLeft: NSPoint? = nil) {
        panelController.show(
            rootView: StampStudioView(
                viewModel: viewModel,
                onClosePanel: { [weak self] in
                    self?.panelController.close()
                }
            ),
            at: screenTopLeft
        )
    }

    func toggleFloatingPanelWithFreshSelection() {
        panelController.toggle(
            rootView: StampStudioView(
                viewModel: viewModel,
                onClosePanel: { [weak self] in
                    self?.panelController.close()
                }
            )
        )
        Task {
            await viewModel.refreshFinderSelectionIfAppropriate()
        }
    }

    /// Entrada directa desde el menú contextual del Finder (Servicios -> Estampar con FinderStamp) sin depender de Xcode.
    @objc func stampFromFinderService(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        guard let urls = pboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else {
            return
        }

        viewModel.setTargetURLs(urls, sourceLabel: "Servicios del Finder")
        openFloatingPanel()
    }

    func handleIncomingURL(_ url: URL) {
        guard url.scheme == AppGroupConfig.urlScheme else { return }
        consumePendingFinderSyncHandoff()
    }

    private func consumePendingFinderSyncHandoff() {
        guard let handoff = viewModel.store.readHandoff(clearAfterReading: true) else {
            return
        }

        if handoff.action == .openSelector {
            openFloatingPanel()
        }

        Task {
            await viewModel.handleFinderSyncHandoff(handoff)
        }
    }
}
