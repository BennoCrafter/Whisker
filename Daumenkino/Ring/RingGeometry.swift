import Foundation

struct RingSelection: Equatable {
    var item: Int
    var child: Int?
}

/// Positions around the center. Angles run clockwise from the top; offsets have y pointing up.
struct RingGeometry {
    let layout: RingLayout
    /// Number of submenu items for every ring item.
    let children: [Int]

    init(layout: RingLayout, items: [RingItem]) {
        self.init(layout: layout, children: items.map(\.children.count))
    }

    init(layout: RingLayout, children: [Int]) {
        self.layout = layout
        self.children = children
    }

    var childSize: Double { layout.itemSize * 0.85 }

    var radius: Double {
        guard children.count > 1 else { return layout.distance }
        return max(layout.distance, (layout.itemSize + layout.gap) / (2 * sin(.pi / Double(children.count))))
    }

    var childRadius: Double { radius + layout.itemSize + layout.gap }

    /// Side length of the square that holds everything, with room for the enlarged selected item.
    var size: Double {
        let reach = children.contains { $0 > 0 } ? childRadius + childSize / 2 : radius + layout.itemSize / 2
        return 2 * (reach + 24)
    }

    func angle(of item: Int) -> Double { Double(item) / Double(children.count) * 2 * .pi }

    func angle(of child: Int, in item: Int) -> Double {
        angle(of: item) + (Double(child) - Double(children[item] - 1) / 2) * childStep
    }

    private var childStep: Double { 2 * asin(min(1, (childSize + layout.gap) / (2 * childRadius))) }

    func selection(at offset: CGPoint, current: RingSelection?) -> RingSelection? {
        let distance = hypot(offset.x, offset.y)
        guard distance >= layout.deadZone, !children.isEmpty else { return nil }
        let angle = atan2(offset.x, offset.y)
        let count = children.count
        let nearest = (Int((angle / (2 * .pi) * Double(count)).rounded()) + count) % count

        // An open submenu keeps the cursor, even where it spreads in front of the neighboring items.
        if distance > (radius + childRadius) / 2 {
            for item in [current?.item, nearest].compactMap({ $0 }) where children[item] > 0 {
                let turn = remainder(angle - self.angle(of: item), 2 * .pi)
                let child = Int((turn / childStep + Double(children[item] - 1) / 2).rounded())
                if (0..<children[item]).contains(child) { return RingSelection(item: item, child: child) }
            }
        }
        return RingSelection(item: nearest)
    }

    /// Centers the ring on the cursor but keeps it fully on screen.
    func frame(around cursor: CGPoint, in screen: CGRect) -> CGRect {
        CGRect(
            x: max(min(cursor.x - size / 2, screen.maxX - size), screen.minX),
            y: max(min(cursor.y - size / 2, screen.maxY - size), screen.minY),
            width: size, height: size
        )
    }
}
