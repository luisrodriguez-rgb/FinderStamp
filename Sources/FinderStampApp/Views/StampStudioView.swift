import AppKit
import FinderStampCore
import SwiftUI

/// Vista principal minimalista de FinderStamp: ventana movible, vista previa interactiva,
/// inclinación, lote multi-carpeta, detección en vivo del Finder y botones táctiles sin lag.
public struct StampStudioView: View {
    @Bindable var viewModel: StampStudioViewModel
    var onOpenFloatingPanel: (() -> Void)?
    var onDetachToFloatingPanel: ((NSPoint?) -> Void)?
    var onClosePanel: (() -> Void)?

    @State private var showOptionsDrawer = false
    @State private var isLibraryDropTargeted = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    public init(
        viewModel: StampStudioViewModel,
        onOpenFloatingPanel: (() -> Void)? = nil,
        onDetachToFloatingPanel: ((NSPoint?) -> Void)? = nil,
        onClosePanel: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onOpenFloatingPanel = onOpenFloatingPanel
        self.onDetachToFloatingPanel = onDetachToFloatingPanel
        self.onClosePanel = onClosePanel
    }

    private var calculatedHeight: CGFloat {
        let base: CGFloat = showOptionsDrawer ? 678 : 530
        let stripExtra: CGFloat = viewModel.selectedItems.isEmpty ? 0 : 32
        let permissionExtra: CGFloat = viewModel.automationPermission != .granted ? 58 : 0
        return base + stripExtra + permissionExtra
    }

    public var body: some View {
        VStack(spacing: 12) {
            headerBar

            if viewModel.automationPermission != .granted {
                permissionCard
            }

            PreviewCardView(viewModel: viewModel)

            if showOptionsDrawer {
                optionsDrawer
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            librarySection

            footerActions
        }
        .padding(14)
        .frame(width: 356, height: calculatedHeight)
        .background(StampStudioTheme.surfaceBackground)
        .preferredColorScheme(.dark)
        .background(keyboardShortcutsLayer)
        .onAppear {
            Task { await viewModel.refreshFinderSelectionIfAppropriate() }
            viewModel.startLiveSelectionWatcher()
        }
        .onDisappear {
            viewModel.stopLiveSelectionWatcher()
        }
        .sheet(isPresented: $viewModel.isShowingBadgeCreator) {
            BadgeCreatorSheet(compositor: viewModel.compositor) { name, style in
                viewModel.addCustomBadge(name: name, style: style)
            }
            .preferredColorScheme(.dark)
        }
    }

    // MARK: - Hidden Keyboard Shortcuts (⌘1..⌘6, ⌘R, Esc)

    private var keyboardShortcutsLayer: some View {
        ZStack {
            ForEach(0..<6, id: \.self) { idx in
                Button("") {
                    viewModel.selectStickerAtShortcutIndex(idx)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
            }

            Button("") {
                Task { await viewModel.refreshFinderSelection() }
            }
            .keyboardShortcut("r", modifiers: .command)

            if let onClosePanel {
                Button("") {
                    onClosePanel()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Draggable Minimal Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            // Zona arrastrable: mueve la ventana flotante libremente o desacopla el popover
            HStack(spacing: 10) {
                Image(nsImage: viewModel.appLogoImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                Text("FinderStamp")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)

                Spacer(minLength: 8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .overlay(WindowDragHandle(onDetachIfPopover: onDetachToFloatingPanel))
            .help("Arrastra para mover la ventana libremente")

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showOptionsDrawer.toggle()
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(TactileIconButtonStyle(isActive: showOptionsDrawer))
            .help("Posición, inclinación, tamaño y búsqueda")

            if let onOpenFloatingPanel {
                Button {
                    onOpenFloatingPanel()
                } label: {
                    Image(systemName: "macwindow.on.rectangle")
                }
                .buttonStyle(TactileIconButtonStyle())
                .help("Abrir como ventana flotante movible")
            }

            Menu {
                Toggle("Estampar con 1 clic", isOn: $viewModel.singleClickStampsImmediately)
                Toggle("Cerrar ventana tras estampar", isOn: $viewModel.closePanelAfterStamp)
                Toggle("Añadir etiqueta de Finder", isOn: $viewModel.configuration.addFinderTag)

                Divider()

                Button("Elegir archivos o carpetas...") {
                    viewModel.pickFilesViaOpenPanel(append: false)
                }

                Button("Añadir más carpetas al lote...") {
                    viewModel.pickFilesViaOpenPanel(append: true)
                }

                Button("Refrescar selección del Finder (⌘R)") {
                    Task { await viewModel.refreshFinderSelection() }
                }

                Button("Ver selección en Finder") {
                    viewModel.revealSelectedInFinder()
                }
                .disabled(viewModel.selectedItems.isEmpty)

                Button("Conceder permisos...") {
                    Task { await viewModel.requestAllPermissions() }
                }

                Divider()

                Button("Salir de FinderStamp") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.90))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(StampStudioTheme.elevatedSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Preferencias y acciones")
        }
    }

    // MARK: - Single 1-Click Permission Card

    private var permissionCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("Acceso directo al Finder")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text(
                    viewModel.automationPermission == .denied
                        ? "Activa FinderStamp en Automatización."
                        : "Autoriza una vez para detectar tu selección al vuelo."
                )
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.74))
                .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                Task { await viewModel.requestAllPermissions() }
            } label: {
                if viewModel.isRequestingPermissions {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("Conceder permisos")
                        .font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(TactileActionButtonStyle(prominent: true, tint: .orange))
            .disabled(viewModel.isRequestingPermissions)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                )
        )
    }

    // MARK: - Collapsible Options Drawer (7 Positions, Size, Rotation & Filter)

    private var hasCustomPlacementAdjustments: Bool {
        abs(viewModel.configuration.rotationDegrees) > 0.1
            || abs(viewModel.configuration.offsetX) > 0.005
            || abs(viewModel.configuration.offsetY) > 0.005
    }

    private var optionsDrawer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                Text("Posición")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.70))

                HStack(spacing: 3) {
                    ForEach(StampCorner.allCases) { corner in
                        let isSelected = viewModel.configuration.corner == corner
                        Button {
                            viewModel.configuration.corner = corner
                            viewModel.configuration.offsetX = 0
                            viewModel.configuration.offsetY = 0
                        } label: {
                            Text(corner.shortLabel)
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 22)
                                .background(
                                    isSelected ? StampStudioTheme.accentBlue : StampStudioTheme.elevatedSurface,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .help(corner.displayName)
                    }
                }

                Spacer()

                Toggle("Sombra", isOn: $viewModel.configuration.dropShadowEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.88))
            }

            HStack(spacing: 8) {
                Text("Tamaño")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.70))
                    .frame(width: 58, alignment: .leading)

                Slider(
                    value: $viewModel.configuration.relativeScale,
                    in: 0.22...0.75,
                    step: 0.01
                )

                Text("\(Int(viewModel.configuration.relativeScale * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(width: 34, alignment: .trailing)
            }

            HStack(spacing: 6) {
                Text("Inclinación")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.70))
                    .frame(width: 58, alignment: .leading)

                Slider(
                    value: $viewModel.configuration.rotationDegrees,
                    in: -30.0...30.0,
                    step: 1.0
                )

                HStack(spacing: 3) {
                    ForEach([-10, 0, 10], id: \.self) { preset in
                        let isSelected = Int(round(viewModel.configuration.rotationDegrees)) == preset
                        Button("\(preset)°") {
                            viewModel.configuration.rotationDegrees = Double(preset)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(
                            isSelected ? StampStudioTheme.accentBlue : StampStudioTheme.elevatedSurface,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .buttonStyle(.plain)
                    }
                }

                Text("\(Int(round(viewModel.configuration.rotationDegrees)))°")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(width: 28, alignment: .trailing)
            }

            if hasCustomPlacementAdjustments {
                HStack {
                    Text("Arrastra sobre la vista previa para mover libremente")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Button("Restablecer posición") {
                        viewModel.resetPlacementAdjustments()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(StampStudioTheme.elevatedSurface, in: Capsule())
                    .buttonStyle(.plain)
                }
            }

            DarkSegmentedFilter(selection: $viewModel.libraryFilter) { $0.rawValue }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                TextField("Buscar sticker...", text: $viewModel.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.white)
                if !viewModel.searchQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(StampStudioTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StampStudioTheme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(StampStudioTheme.cardBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Clean 2x2 Nano Banana Sticker Grid

    private var librarySection: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Stickers")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.78))

                Spacer()

                Menu {
                    Button {
                        viewModel.importStickersViaOpenPanel()
                    } label: {
                        Label("Importar PNG / SVG...", systemImage: "photo.badge.plus")
                    }

                    Button {
                        viewModel.isShowingBadgeCreator = true
                    } label: {
                        Label("Nueva etiqueta...", systemImage: "tag.fill")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(StampStudioTheme.elevatedSurface, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Importar sticker PNG/SVG o crear etiqueta")
            }

            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(Array(viewModel.filteredStickers.enumerated()), id: \.element.id) { index, sticker in
                        stickerCell(sticker, shortcutIndex: index < 6 ? index : nil)
                    }
                }
                .padding(2)
            }
            .frame(maxHeight: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isLibraryDropTargeted ? StampStudioTheme.accentBlue : Color.clear,
                        style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                    )
            )
            .onDrop(of: [.fileURL], isTargeted: $isLibraryDropTargeted) { providers in
                FileDropHelper.handleDrop(providers) { urls in
                    let stickerURLs = urls.filter {
                        StickerLibraryStore.supportedImportExtensions.contains($0.pathExtension.lowercased())
                    }
                    if !stickerURLs.isEmpty {
                        await viewModel.importStickerFiles(stickerURLs)
                    }
                }
            }
        }
    }

    private func stickerCell(_ sticker: StickerItem, shortcutIndex: Int?) -> some View {
        let isSelected = viewModel.selectedSticker?.id == sticker.id

        return Button {
            if viewModel.singleClickStampsImmediately {
                Task {
                    let ok = await viewModel.stampImmediately(sticker)
                    if ok && viewModel.closePanelAfterStamp {
                        onClosePanel?()
                    }
                }
            } else {
                viewModel.selectSticker(sticker)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if let thumb = viewModel.thumbnail(for: sticker) {
                        Image(nsImage: thumb)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(height: 44)
                            .padding(.horizontal, 6)
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(.white.opacity(0.4))
                            .frame(height: 44)
                    }

                    if let shortcutIndex {
                        Text("⌘\(shortcutIndex + 1)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.65))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.35), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46)

                Text(sticker.name)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.85))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(TactileTileButtonStyle(isSelected: isSelected))
        .help(
            viewModel.singleClickStampsImmediately
                ? "Clic: estampar al instante"
                : "Clic: previsualizar · Clic derecho: estampar ahora"
        )
        .contextMenu {
            Button {
                Task {
                    let ok = await viewModel.stampImmediately(sticker)
                    if ok && viewModel.closePanelAfterStamp {
                        onClosePanel?()
                    }
                }
            } label: {
                Label("Estampar ahora", systemImage: "checkmark.seal.fill")
            }
            .disabled(!viewModel.canApply)

            Divider()

            Button(role: .destructive) {
                viewModel.deleteSticker(sticker)
            } label: {
                Label("Eliminar de la librería", systemImage: "trash")
            }
        }
    }

    // MARK: - Clean Footer

    @ViewBuilder
    private var undoButton: some View {
        if viewModel.canUndo {
            Button("Deshacer") {
                Task { await viewModel.undoLastOperation() }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(StampStudioTheme.elevatedSurface, in: Capsule())
            .buttonStyle(.plain)
        }
    }

    private var footerActions: some View {
        VStack(spacing: 8) {
            if let progress = viewModel.batchProgress, viewModel.isProcessingBatch {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                    HStack {
                        Text(progress.currentFileName.isEmpty ? "Estampando..." : progress.currentFileName)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.70))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(progress.completed)/\(progress.total)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.70))
                    }
                }
            } else if let error = viewModel.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red.opacity(0.95))
                        .lineLimit(2)
                        .help(error)
                    Spacer()
                    undoButton
                }
            } else if let status = viewModel.statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                    Spacer()
                    undoButton
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.restoreOriginalForBatch() }
                } label: {
                    Label("Restaurar", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(TactileActionButtonStyle(prominent: false))
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!viewModel.canRestore)
                .help("Devolver miniatura original (⌘⌫)")

                Button {
                    Task {
                        let ok = await viewModel.applySelectedStickerToBatch()
                        if ok && viewModel.closePanelAfterStamp {
                            onClosePanel?()
                        }
                    }
                } label: {
                    let count = viewModel.selectedItems.count
                    Label(
                        count > 1 ? "Estampar (\(count))" : "Estampar",
                        systemImage: "checkmark.seal.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(TactileActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!viewModel.canApply)
                .help("Estampar en el lote actual (↩)")
            }
        }
    }
}
