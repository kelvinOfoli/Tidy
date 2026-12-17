import CoreGraphics

public enum TileStatus: Equatable, Sendable {
    case open
    /// Close was pressed; waiting to see the window disappear.
    case closing
    /// The window is gone. The tile keeps its slot so nothing else moves.
    case closed
    /// Close was pressed but the window is still there, usually a "Save changes?" prompt.
    case needsAttention
}

public enum MoveDirection: Sendable {
    case left, right, up, down
}

/// The state of one overlay session: a frozen layout plus each tile's status and the selection.
public struct TileBoard: Equatable, Sendable {
    public let layout: GridLayout
    public private(set) var status: [UInt32: TileStatus]
    public private(set) var selection: UInt32?

    public init(layout: GridLayout) {
        self.layout = layout
        self.status = Dictionary(uniqueKeysWithValues: layout.tiles.map { ($0.id, .open) })
        self.selection = nil
    }

    public func status(of id: UInt32) -> TileStatus? { status[id] }

    public var openCount: Int { status.values.filter { $0 != .closed }.count }
    public var closedCount: Int { status.values.filter { $0 == .closed }.count }

    public func isSelectable(_ id: UInt32) -> Bool {
        guard let s = status[id] else { return false }
        return s != .closed
    }

    public mutating func select(_ id: UInt32?) {
        guard let id else { selection = nil; return }
        if isSelectable(id) { selection = id }
    }

    /// Changing status never touches the layout. When the selected tile closes,
    /// the selection hops to the nearest tile that is still open.
    public mutating func setStatus(_ new: TileStatus, for id: UInt32) {
        guard status[id] != nil else { return }
        status[id] = new
        if new == .closed, selection == id {
            selection = nearestSelectable(to: id)
        }
    }

    public mutating func moveSelection(_ direction: MoveDirection) {
        guard let current = selection, let from = layout.tile(current) else {
            selection = layout.tiles.first { isSelectable($0.id) }?.id
            return
        }
        if let next = Self.neighbour(of: from.frame, direction: direction,
                                     among: layout.tiles.filter { $0.id != current && isSelectable($0.id) }) {
            selection = next
        }
    }

    func nearestSelectable(to id: UInt32) -> UInt32? {
        guard let origin = layout.tile(id)?.frame else { return nil }
        return layout.tiles
            .filter { $0.id != id && isSelectable($0.id) }
            .min { Self.distance(origin, $0.frame) < Self.distance(origin, $1.frame) }?.id
    }

    static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = a.midX - b.midX, dy = a.midY - b.midY
        return dx * dx + dy * dy
    }

    /// Picks the closest tile whose centre lies in the given direction, preferring
    /// tiles that are well aligned (same row for left/right, overlapping columns for up/down).
    static func neighbour(of from: CGRect, direction: MoveDirection, among tiles: [PlacedTile]) -> UInt32? {
        func score(_ to: CGRect) -> CGFloat? {
            let dx = to.midX - from.midX, dy = to.midY - from.midY
            let (along, across): (CGFloat, CGFloat)
            switch direction {
            case .left: (along, across) = (-dx, dy)
            case .right: (along, across) = (dx, dy)
            case .up: (along, across) = (-dy, dx)
            case .down: (along, across) = (dy, dx)
            }
            guard along > 1 else { return nil }
            return along + abs(across) * 2
        }
        return tiles
            .compactMap { t in score(t.frame).map { (t.id, $0) } }
            .min { $0.1 < $1.1 }?.0
    }
}
