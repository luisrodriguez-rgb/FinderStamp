import FinderStampCore
import SwiftUI

/// Tarjeta interactiva de vista previa: permite arrastrar el sticker libremente sobre el ícono,
/// navegar entre múltiples carpetas/videos y acumular o quitar elementos del lote.
struct PreviewCardView: View {
    @Bindable var viewModel: StampStudioViewModel
    @State private var isDropTargeted = false
    @State private var dragStartOffset: CGSize?
    @State private var lastDragRefreshTime: Date = .distantPast

    private let previewFrameSide: CGFloat = 116

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(StampStudioTheme.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? StampStudioTheme.accentBlue : StampStudioTheme.cardBorder,
                                style: StrokeStyle(
                                    lineWidth: isDropTargeted ? 2 : 1,
                                    dash: isDropTargeted ? [6, 4] : []
                                )
                            )
                    )

                if let item = viewModel.activePreviewItem {
                    VStack(spacing: 6) {
                        ZStack {
                            if let previewImage = viewModel.previewImage {
                                Image(nsImage: previewImage)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .frame(width: previewFrameSide, height: previewFrameSide)
                                    .contentShape(Rectangle())
                                    .gesture(stickerPlacementDragGesture)
                                    .help("Arrastra sobre la vista previa para mover el sello donde quieras")
                                    .transition(.opacity)
                            } else {
                                ProgressView()
                                    .controlSize(.regular)
                                    .frame(width: previewFrameSide, height: previewFrameSide)
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: item.isDirectory ? "folder.fill" : (item.isVideo ? "film.fill" : "doc.fill"))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                            Text(item.displayName)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(StampStudioTheme.elevatedSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 14)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.white.opacity(0.60))

                        Text("Selecciona en Finder o arrastra carpetas aquí")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .multilineTextAlignment(.center)

                        Button {
                            viewModel.pickFilesViaOpenPanel(append: false)
                        } label: {
                            Label("Elegir videos o carpetas...", systemImage: "folder.badge.plus")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(TactileActionButtonStyle(prominent: false))
                    }
                    .padding(14)
                }

                // Flechas < > cuando hay múltiples elementos
                if viewModel.selectedItems.count > 1 {
                    HStack {
                        Button {
                            viewModel.cyclePreviewItem(delta: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(StampStudioTheme.elevatedSurface, in: Circle())
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            viewModel.cyclePreviewItem(delta: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(StampStudioTheme.elevatedSurface, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                }

                // Esquinas superiores: contador (izq.) + revelar en Finder (der.)
                if !viewModel.selectedItems.isEmpty {
                    HStack {
                        Text("\(viewModel.previewItemIndex + 1)/\(viewModel.selectedItems.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(StampStudioTheme.elevatedSurface, in: Capsule())

                        Spacer()

                        HStack(spacing: 6) {
                            if viewModel.isGeneratingPreview && viewModel.previewImage != nil {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.75)
                            }

                            Button {
                                viewModel.revealSelectedInFinder()
                            } label: {
                                Image(systemName: "magnifyingglass")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .frame(width: 24, height: 24)
                                    .background(StampStudioTheme.elevatedSurface, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Mostrar lote en Finder")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(10)
                }
            }
            .frame(height: 164)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                FileDropHelper.handleDrop(providers) { urls in
                    if viewModel.selectedItems.isEmpty {
                        viewModel.setTargetURLs(urls, sourceLabel: "arrastrar y soltar")
                    } else {
                        viewModel.appendTargetURLs(urls, sourceLabel: "arrastrar y soltar")
                    }
                }
            }

            if !viewModel.selectedItems.isEmpty {
                batchSelectionStrip
            }
        }
    }

    // MARK: - Free Sticker Drag Positioning

    private var stickerPlacementDragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragStartOffset == nil {
                    dragStartOffset = CGSize(
                        width: viewModel.configuration.offsetX,
                        height: viewModel.configuration.offsetY
                    )
                }
                guard let start = dragStartOffset else { return }

                let now = Date()
                guard now.timeIntervalSince(lastDragRefreshTime) >= 0.055 else { return }
                lastDragRefreshTime = now

                viewModel.configuration.offsetX = clampOffset(start.width + value.translation.width / previewFrameSide)
                viewModel.configuration.offsetY = clampOffset(start.height + value.translation.height / previewFrameSide)
            }
            .onEnded { value in
                let start = dragStartOffset ?? CGSize(
                    width: viewModel.configuration.offsetX,
                    height: viewModel.configuration.offsetY
                )
                viewModel.configuration.offsetX = clampOffset(start.width + value.translation.width / previewFrameSide)
                viewModel.configuration.offsetY = clampOffset(start.height + value.translation.height / previewFrameSide)
                dragStartOffset = nil
            }
    }

    private func clampOffset(_ value: Double) -> Double {
        max(-0.45, min(0.45, value))
    }

    // MARK: - Multi-Folder / File Batch Strip

    private var batchSelectionStrip: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.pickFilesViaOpenPanel(append: true)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(StampStudioTheme.accentBlue, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Añadir más carpetas o videos al lote")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(viewModel.selectedItems.enumerated()), id: \.element.id) { index, item in
                        let isActive = index == viewModel.previewItemIndex
                        HStack(spacing: 4) {
                            Button {
                                viewModel.previewItemIndex = index
                                viewModel.schedulePreviewRefresh(immediate: true)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: item.isDirectory ? "folder.fill" : "film.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.65))
                                    Text(item.displayName)
                                        .font(.caption2.weight(isActive ? .semibold : .regular))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                viewModel.removeTargetItem(item)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            .buttonStyle(.plain)
                            .help("Quitar del lote")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            isActive ? StampStudioTheme.accentBlue.opacity(0.28) : StampStudioTheme.elevatedSurface,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                isActive ? StampStudioTheme.accentBlue : Color.white.opacity(0.10),
                                lineWidth: 1
                            )
                        )
                    }
                }
            }

            if viewModel.selectedItems.count > 1 {
                Button("Limpiar") {
                    viewModel.clearTargetItems()
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(StampStudioTheme.elevatedSurface, in: Capsule())
                .buttonStyle(.plain)
            }
        }
    }
}
