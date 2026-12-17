import CoreGraphics

/// One window to place: its id and its real size (only the aspect ratio matters).
public struct LayoutItem: Equatable, Sendable {
    public var id: UInt32
    public var size: CGSize

    public init(id: UInt32, size: CGSize) {
        self.id = id
        self.size = size
    }
}

/// A titled group of windows, usually one Space ("Desktop 2").
public struct LayoutSectionInput: Equatable, Sendable {
    public var title: String
    public var items: [LayoutItem]

    public init(title: String, items: [LayoutItem]) {
        self.title = title
        self.items = items
    }
}

public struct PlacedTile: Equatable, Sendable {
    public let id: UInt32
    /// Thumbnail frame, top-left origin, in content coordinates.
    public let frame: CGRect
    public let section: Int
}

public struct PlacedSection: Equatable, Sendable {
    public let title: String
    public let headerFrame: CGRect
}

/// A finished layout. It is computed once when the overlay opens and never recomputed
/// while it is open, which is what keeps tiles from moving when windows close.
public struct GridLayout: Equatable, Sendable {
    public let sections: [PlacedSection]
    public let tiles: [PlacedTile]
    public let contentSize: CGSize
    public let rowHeight: CGFloat

    public func tile(_ id: UInt32) -> PlacedTile? {
        tiles.first { $0.id == id }
    }
}

public struct LayoutMetrics: Equatable, Sendable {
    public var horizontalPadding: CGFloat = 48
    public var verticalPadding: CGFloat = 24
    public var columnSpacing: CGFloat = 28
    /// Room under each thumbnail for its title.
    public var rowSpacing: CGFloat = 44
    public var headerHeight: CGFloat = 30
    public var sectionSpacing: CGFloat = 28
    public var minRowHeight: CGFloat = 110
    public var maxRowHeight: CGFloat = 420
    /// Very wide or very tall windows are drawn with a clamped aspect ratio.
    public var minAspect: CGFloat = 0.55
    public var maxAspect: CGFloat = 2.4

    public init() {}
}

public enum LayoutEngine {
    /// Lays sections out top to bottom. Inside a section, tiles share one row height,
    /// keep their window's aspect ratio, and wrap into centred rows. The row height is the
    /// largest one that fits everything on screen; if even the minimum does not fit,
    /// the minimum is used and the content scrolls.
    public static func layout(
        _ sections: [LayoutSectionInput],
        in size: CGSize,
        metrics m: LayoutMetrics = LayoutMetrics()
    ) -> GridLayout {
        let sections = sections.filter { !$0.items.isEmpty }
        let maxRow = max(m.minRowHeight, min(m.maxRowHeight, size.height * 0.5))

        let atMax = build(sections, width: size.width, rowHeight: maxRow, m)
        if atMax.contentSize.height <= size.height { return atMax }

        let atMin = build(sections, width: size.width, rowHeight: m.minRowHeight, m)
        if atMin.contentSize.height > size.height { return atMin }

        var lo = m.minRowHeight, hi = maxRow, best = atMin
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            let candidate = build(sections, width: size.width, rowHeight: mid, m)
            if candidate.contentSize.height <= size.height {
                best = candidate
                lo = mid
            } else {
                hi = mid
            }
        }
        return best
    }

    static func build(_ sections: [LayoutSectionInput], width: CGFloat, rowHeight h: CGFloat, _ m: LayoutMetrics) -> GridLayout {
        let usable = max(1, width - 2 * m.horizontalPadding)
        var y = m.verticalPadding
        var placedSections: [PlacedSection] = []
        var tiles: [PlacedTile] = []

        for (s, section) in sections.enumerated() {
            if s > 0 { y += m.sectionSpacing }
            placedSections.append(PlacedSection(
                title: section.title,
                headerFrame: CGRect(x: m.horizontalPadding, y: y, width: usable, height: m.headerHeight)
            ))
            y += m.headerHeight

            // Greedy row packing.
            var rows: [[(id: UInt32, w: CGFloat)]] = [[]]
            var rowWidth: CGFloat = 0
            for item in section.items {
                let aspect = item.size.height > 0 ? item.size.width / item.size.height : 1
                let w = min(usable, h * min(m.maxAspect, max(m.minAspect, aspect)))
                let needed = rows[rows.count - 1].isEmpty ? w : rowWidth + m.columnSpacing + w
                if needed > usable, !rows[rows.count - 1].isEmpty {
                    rows.append([(item.id, w)])
                    rowWidth = w
                } else {
                    rows[rows.count - 1].append((item.id, w))
                    rowWidth = needed
                }
            }

            for row in rows {
                let total = row.map(\.w).reduce(0, +) + CGFloat(max(0, row.count - 1)) * m.columnSpacing
                var x = m.horizontalPadding + (usable - total) / 2
                for cell in row {
                    tiles.append(PlacedTile(id: cell.id, frame: CGRect(x: x, y: y, width: cell.w, height: h), section: s))
                    x += cell.w + m.columnSpacing
                }
                y += h + m.rowSpacing
            }
        }

        return GridLayout(
            sections: placedSections,
            tiles: tiles,
            contentSize: CGSize(width: width, height: y - m.rowSpacing + m.verticalPadding + (tiles.isEmpty ? m.rowSpacing : 0)),
            rowHeight: h
        )
    }
}
