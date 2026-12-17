import CoreGraphics
import Testing
@testable import StayPutCore

private let screen = CGSize(width: 1728, height: 1050)

private func items(_ count: Int, start: UInt32 = 1, size: CGSize = CGSize(width: 1400, height: 900)) -> [LayoutItem] {
    (0..<count).map { LayoutItem(id: start + UInt32($0), size: size) }
}

@Test func tilesStayInsideTheScreenAndNeverOverlap() {
    let layout = LayoutEngine.layout([
        LayoutSectionInput(title: "Desktop 1", items: items(7)),
        LayoutSectionInput(title: "Desktop 2", items: items(3, start: 100, size: CGSize(width: 600, height: 1000))),
    ], in: screen)

    #expect(layout.tiles.count == 10)
    #expect(layout.contentSize.height <= screen.height)
    for t in layout.tiles {
        #expect(t.frame.minX >= 0 && t.frame.maxX <= screen.width)
    }
    for (i, a) in layout.tiles.enumerated() {
        for b in layout.tiles[(i + 1)...] {
            #expect(!a.frame.intersects(b.frame), "\(a.id) overlaps \(b.id)")
        }
    }
}

@Test func fewWindowsGetBigTilesManyWindowsGetSmallerOnes() {
    let few = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(2))], in: screen)
    let many = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(30))], in: screen)
    #expect(few.rowHeight > many.rowHeight)
}

@Test func tooManyWindowsScrollInsteadOfShrinkingForever() {
    let huge = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(200))], in: screen)
    #expect(huge.rowHeight == LayoutMetrics().minRowHeight)
    #expect(huge.contentSize.height > screen.height)
}

@Test func emptySectionsAreDropped() {
    let layout = LayoutEngine.layout([
        LayoutSectionInput(title: "Empty", items: []),
        LayoutSectionInput(title: "Desktop 2", items: items(1)),
    ], in: screen)
    #expect(layout.sections.map(\.title) == ["Desktop 2"])
}

// The whole point of the app: closing windows must not move the other tiles.
@Test func closingTilesNeverMovesTheOthers() {
    let layout = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(9))], in: screen)
    var board = TileBoard(layout: layout)
    let before = board.layout.tiles

    for id in [UInt32(1), 5, 9, 2] {
        board.setStatus(.closing, for: id)
        board.setStatus(.closed, for: id)
    }

    #expect(board.layout.tiles == before)
    #expect(board.closedCount == 4)
    #expect(board.openCount == 5)
}

@Test func selectionSkipsToNearestOpenTileWhenTheSelectedOneCloses() {
    let layout = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(3))], in: CGSize(width: 3000, height: 800))
    var board = TileBoard(layout: layout)
    board.select(2)
    board.setStatus(.closed, for: 2)
    #expect(board.selection == 1 || board.selection == 3)
    #expect(board.selection != 2)
}

@Test func closedTilesCannotBeSelected() {
    let layout = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(3))], in: CGSize(width: 3000, height: 800))
    var board = TileBoard(layout: layout)
    board.setStatus(.closed, for: 2)
    board.select(2)
    #expect(board.selection == nil)

    board.select(1)
    board.moveSelection(.right)
    #expect(board.selection == 3, "arrow keys jump over the closed gap")
}

@Test func arrowKeysFollowTheGrid() {
    // Force a 2x2 grid with a narrow screen.
    var m = LayoutMetrics()
    m.minRowHeight = 200
    m.maxRowHeight = 200
    let layout = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(4, size: CGSize(width: 400, height: 400)))],
                                     in: CGSize(width: 600, height: 2000), metrics: m)
    var board = TileBoard(layout: layout)
    board.select(1)
    board.moveSelection(.right); #expect(board.selection == 2)
    board.moveSelection(.down); #expect(board.selection == 4)
    board.moveSelection(.left); #expect(board.selection == 3)
    board.moveSelection(.up); #expect(board.selection == 1)
    board.moveSelection(.up); #expect(board.selection == 1, "nothing above, stays put")
}

@Test func needsAttentionTilesStaySelectable() {
    let layout = LayoutEngine.layout([LayoutSectionInput(title: "A", items: items(2))], in: screen)
    var board = TileBoard(layout: layout)
    board.setStatus(.needsAttention, for: 1)
    board.select(1)
    #expect(board.selection == 1)
    #expect(board.openCount == 2)
}
