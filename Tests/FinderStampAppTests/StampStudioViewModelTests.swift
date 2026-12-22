import FinderStampCore
import Foundation
import Testing
@testable import FinderStampApp

@Suite("StampStudioViewModel: lote manual, concurrencia y deshacer")
@MainActor
struct StampStudioViewModelTests {
    private let root: URL
    private let store: StickerLibraryStore
    private let viewModel: StampStudioViewModel
    private let files: [URL]

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderStampVM-\(UUID().uuidString)", isDirectory: true)
        store = StickerLibraryStore(
            baseDirectoryURL: root.appendingPathComponent("Support", isDirectory: true),
            sharedContainerURL: root.appendingPathComponent("Group", isDirectory: true)
        )
        viewModel = StampStudioViewModel(store: store)
        files = try ["A.txt", "B.txt", "C.txt"].map { [root] name in
            let url = root.appendingPathComponent(name)
            try name.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    private var names: [String] { viewModel.selectedItems.map(\.displayName) }
    private func cleanUp() { try? FileManager.default.removeItem(at: root) }
    private func label(_ text: String) throws -> StickerItem {
        try #require(viewModel.stickers.first { $0.isBadge && $0.name == text })
    }

    @Test("La selección del Finder no reemplaza un lote manual, y vuelve a seguirse al limpiarlo")
    func finderSelectionDoesNotReplaceManualBatch() {
        defer { cleanUp() }
        viewModel.applyObservedFinderSelection([files[2]])
        #expect(names == ["C.txt"])

        viewModel.setTargetURLs([files[0]], sourceLabel: "arrastrar y soltar")
        viewModel.appendTargetURLs([files[1]])
        viewModel.applyObservedFinderSelection([files[1]])
        viewModel.applyObservedFinderSelection([])
        #expect(names == ["A.txt", "B.txt"])

        viewModel.clearTargetItems()
        viewModel.applyObservedFinderSelection([files[2]])
        #expect(names == ["C.txt"])
    }

    @Test("Un segundo lote se rechaza mientras hay otro en curso")
    func overlappingBatchIsRejected() async throws {
        defer { cleanUp() }
        viewModel.setTargetURLs(files, sourceLabel: "manual")
        let uploaded = try label("Subido")
        let pending = try label("Pendiente")

        let first = Task { await viewModel.stampImmediately(uploaded) }
        while !viewModel.isProcessingBatch { await Task.yield() }
        #expect(await viewModel.stampImmediately(pending) == false)
        await viewModel.restoreOriginalForBatch()

        #expect(await first.value)
        #expect(viewModel.selectedSticker?.id == uploaded.id)
        #expect(store.loadDynamicBadges().count == 3)
        #expect(Set(store.loadDynamicBadges().values) == ["uploaded"])
    }

    @Test("Una solicitud del menú de Finder espera al lote en curso en lugar de perderse")
    func finderHandoffWaitsForRunningBatch() async throws {
        defer { cleanUp() }
        viewModel.setTargetURLs([files[0], files[1]], sourceLabel: "manual")
        let uploaded = try label("Subido")
        let first = Task { await viewModel.stampImmediately(uploaded) }
        while !viewModel.isProcessingBatch { await Task.yield() }

        await viewModel.handleFinderSyncHandoff(
            SelectionHandoff(action: .applyLastSticker, filePaths: [files[2].path])
        )
        #expect(await first.value)
        #expect(store.loadDynamicBadges().count == 3)
    }

    @Test("Deshacer revierte la última operación y luego deja de ofrecerse")
    func undoRevertsLastOperation() async throws {
        defer { cleanUp() }
        viewModel.setTargetURLs([files[0]], sourceLabel: "manual")
        #expect(!viewModel.canUndo)
        #expect(await viewModel.stampImmediately(try label("Subido")))
        #expect(await viewModel.stampImmediately(try label("Pendiente")))

        await viewModel.undoLastOperation()
        #expect(Set(store.loadDynamicBadges().values) == ["uploaded"])
        #expect(!viewModel.canUndo)

        await viewModel.restoreOriginalForBatch()
        #expect(store.loadDynamicBadges().isEmpty)
        await viewModel.undoLastOperation()
        #expect(Set(store.loadDynamicBadges().values) == ["uploaded"])
    }
}
