import AppKit
import SwiftUI

/// Controlador de ventana flotante ligera (`NSPanel`) que aparece sobre el Finder
/// al pulsar `⌘⇧S`, desacoplar el menú superior o elegir *"Estampar Sticker..."*.
@MainActor
final class FloatingPanelController {
    private var panel: NSPanel?
    private static let autosaveName = "FinderStampFloatingPanel"

    func show<Content: View>(rootView: Content, at screenTopLeft: NSPoint? = nil) {
        if let existing = panel {
            existing.contentViewController = NSHostingController(rootView: rootView)
            if let screenTopLeft {
                position(existing, topLeft: screenTopLeft)
            }
            bringToFront(existing)
            return
        }

        let hostingController = NSHostingController(rootView: rootView)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 576),
            styleMask: [
                .titled,
                .closable,
                .fullSizeContentView,
                .utilityWindow
            ],
            backing: .buffered,
            defer: false
        )

        newPanel.title = "FinderStamp"
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.appearance = NSAppearance(named: .darkAqua)
        newPanel.backgroundColor = StampStudioTheme.surfaceSolidNSColor
        newPanel.isOpaque = true
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.contentViewController = hostingController
        newPanel.setFrameAutosaveName(Self.autosaveName)

        if let screenTopLeft {
            position(newPanel, topLeft: screenTopLeft)
        } else if !newPanel.setFrameUsingName(Self.autosaveName) {
            newPanel.center()
        }

        self.panel = newPanel
        bringToFront(newPanel)
    }

    func toggle<Content: View>(rootView: Content) {
        if let existing = panel, existing.isVisible {
            existing.orderOut(nil)
        } else {
            show(rootView: rootView)
        }
    }

    func close() {
        panel?.orderOut(nil)
    }

    private func position(_ panel: NSPanel, topLeft: NSPoint) {
        let size = panel.frame.size
        var origin = NSPoint(x: topLeft.x, y: topLeft.y - size.height)
        if let screenFrame = NSScreen.screens.first(where: { $0.visibleFrame.contains(topLeft) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame {
            origin.x = max(screenFrame.minX + 8, min(origin.x, screenFrame.maxX - size.width - 8))
            origin.y = max(screenFrame.minY + 8, min(origin.y, screenFrame.maxY - size.height - 8))
        }
        panel.setFrameOrigin(origin)
    }

    private func bringToFront(_ panel: NSPanel) {
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
    }
}
