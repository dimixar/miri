import Foundation

extension StripSnapshot {
    /// Decide once against the original order; notification order must not
    /// influence either the camera anchor or the recovered focus.
    func removal(of removed: Set<Int>, history: StripHistoryHint? = nil) -> StripRemoval? {
        let survivors = tiles.indices.filter { !removed.contains($0) }
        guard let first = survivors.first, let last = survivors.last else { return nil }
        let shown = visible.filter { tiles.indices.contains($0) }
        let remainingVisible = shown.filter { !removed.contains($0) }
        let removedVisible = shown.filter { removed.contains($0) }
        let oldFocus = tiles.indices.contains(active) ? active : first

        func edge(at index: Int) -> StripEdge {
            guard let position = shown.firstIndex(of: index), shown.count > 1 else { return .center }
            if position == 0 { return .left }
            if position == shown.count - 1 { return .right }
            return .center
        }
        func decision(focus: Int, pin: Int, slot: Int) -> StripRemoval {
            StripRemoval(focus: focus, pin: StripPin(column: tiles[pin].id, slot: slot, edge: edge(at: slot)))
        }
        func nearest(to index: Int) -> Int {
            survivors.min { lhs, rhs in
                let leftDistance = abs(lhs - index)
                let rightDistance = abs(rhs - index)
                return leftDistance == rightDistance ? lhs < rhs : leftDistance < rightDistance
            } ?? first
        }

        // This takes precedence over app preference: surviving user focus is
        // never moved merely to reveal or focus one of its app's other windows.
        if !removed.contains(oldFocus) {
            return decision(focus: oldFocus, pin: oldFocus, slot: oldFocus)
        }

        let previous = history.flatMap { hint in survivors.first { tiles[$0].id == hint.focus } }

        // No visible reference survives. Preserve attention's previous screen
        // position, but let surviving focus history select the new anchor.
        guard let leftmost = remainingVisible.first, let rightmost = remainingVisible.last else {
            let focus = previous ?? recent.first { survivors.contains($0) } ?? nearest(to: oldFocus)
            return decision(focus: focus, pin: focus, slot: oldFocus)
        }

        let leftSibling = oldFocus > 0 && !removed.contains(oldFocus - 1)
            && tiles[oldFocus - 1].app == tiles[oldFocus].app ? oldFocus - 1 : nil
        let rightSibling = oldFocus + 1 < tiles.count && !removed.contains(oldFocus + 1)
            && tiles[oldFocus + 1].app == tiles[oldFocus].app ? oldFocus + 1 : nil

        let siblings = [leftSibling, rightSibling].compactMap { $0 }
        let preferredSibling = recent.first { siblings.contains($0) } ?? siblings.first
        var pin = leftmost
        var slot = pin

        if removedVisible.count == 1, removedVisible[0] == oldFocus {
            switch edge(at: oldFocus) {
            case .center:
                // Only a middle hole needs a direction choice. Prefer the
                // displaced neighbor, then a sibling, then pull from the right.
                let anchor = history.flatMap { hint in
                    remainingVisible.first { abs($0 - oldFocus) == 1 && tiles[$0].id == hint.anchor }
                }
                pin = anchor ?? preferredSibling
                    ?? survivors.first(where: { $0 > oldFocus })
                    ?? survivors.last(where: { $0 < oldFocus }) ?? first
                slot = oldFocus
                // Centering a different-width replacement would move both
                // sides. Pin the side opposite the incoming neighbor instead.
                if tiles[pin].width != tiles[oldFocus].width,
                   let stationary = remainingVisible.first(where: { ($0 < oldFocus) != (pin < oldFocus) }) {
                    pin = stationary
                    slot = stationary
                }
            case .left, .right:
                // Always fill from outside, even when the remaining windows
                // form an app group. Only slide them over at a strip boundary.
                let left = edge(at: oldFocus) == .left
                let hasOutside = left ? first < oldFocus : last > oldFocus
                if hasOutside {
                    pin = left ? rightmost : leftmost
                    slot = pin
                } else {
                    pin = left ? leftmost : rightmost
                    slot = oldFocus
                }
            }
        } else {
            // A batch can leave holes on both sides. One surviving visible
            // anchor lets both halves compact inward without sequential drift.
            pin = remainingVisible.min { abs($0 - oldFocus) < abs($1 - oldFocus) } ?? first
            slot = pin
        }

        // Select the tile which fills the old focus slot after compaction.
        // This is independent of the tile keeping the camera stable.
        let anchorPosition = survivors.firstIndex(of: pin) ?? 0
        var origins = Array(repeating: CGFloat(0), count: survivors.count)
        switch edge(at: slot) {
        case .left: origins[anchorPosition] = tiles[slot].x
        case .center: origins[anchorPosition] = tiles[slot].x + (tiles[slot].width - tiles[pin].width) / 2
        case .right: origins[anchorPosition] = tiles[slot].x + tiles[slot].width - tiles[pin].width
        }
        if anchorPosition > 0 {
            for position in stride(from: anchorPosition - 1, through: 0, by: -1) {
                origins[position] = origins[position + 1] - tiles[survivors[position]].width
            }
        }
        if anchorPosition + 1 < survivors.count {
            for position in (anchorPosition + 1)..<survivors.count {
                origins[position] = origins[position - 1] + tiles[survivors[position - 1]].width
            }
        }
        let target = tiles[oldFocus].x + tiles[oldFocus].width / 2
        // Never pan to recover prior focus or reveal an off-screen sibling.
        // If the outside tile is too wide, keep focus on a fully visible tile.
        let tolerance = max(viewportWidth, 1) * CGFloat.ulpOfOne * 8
        let fitting = survivors.indices.filter { position in
            origins[position] >= -tolerance
                && origins[position] + tiles[survivors[position]].width <= viewportWidth + tolerance
        }
        let candidates = fitting.isEmpty ? Array(survivors.indices) : fitting
        let replacementPosition = candidates.min { lhs, rhs in
            let leftDistance = abs(origins[lhs] + tiles[survivors[lhs]].width / 2 - target)
            let rightDistance = abs(origins[rhs] + tiles[survivors[rhs]].width / 2 - target)
            return leftDistance == rightDistance ? lhs < rhs : leftDistance < rightDistance
        } ?? 0
        let visibleAfter = Set(fitting.map { survivors[$0] })
        let focus = ([previous, preferredSibling].compactMap { $0 } + siblings)
            .first(where: visibleAfter.contains) ?? survivors[replacementPosition]
        return decision(focus: focus, pin: pin, slot: slot)
    }
}
