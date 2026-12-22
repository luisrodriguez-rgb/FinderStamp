import FinderStampCore
import Foundation
import Testing
@testable import FinderStampApp

@Suite("StampStudioViewModel: lote manual")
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
}
