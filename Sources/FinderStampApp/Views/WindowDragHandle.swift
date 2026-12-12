import AppKit
import SwiftUI

/// Área arrastrable nativa para mover la ventana flotante libremente por toda la pantalla
/// (y desacoplar el popover fijo de la barra de menú a ventana flotante movible).
struct WindowDragHandle: NSViewRepresentable {
    var onDetachIfPopover: ((NSPoint?) -> Void)?

    func makeNSView(context: Context) -> DragHandleNSView {
        let view = DragHandleNSView()
        view.onDetachIfPopover = onDetachIfPopover
        return view
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.onDetachIfPopover = onDetachIfPopover
    }

    final class DragHandleNSView: NSView {
        var onDetachIfPopover: ((NSPoint?) -> Void)?

        override var mouseDownCanMoveWindow: Bool {
            onDetachIfPopover == nil
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else {
                super.mouseDown(with: event)
                return
            }

            if let onDetachIfPopover {
                let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
                window.orderOut(nil)
                onDetachIfPopover(topLeft)
                return
            }

            window.performDrag(with: event)
        }
    }
}
