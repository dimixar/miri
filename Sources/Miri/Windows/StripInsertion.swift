extension StripSnapshot {
    /// Choose an insertion from the pre-change strip. Only fully visible tiles
    /// participate in ownership matching and group protection.
    func insertion(for app: String) -> StripInsertion? {
        guard !visible.isEmpty else { return nil }

        let matches = visible.filter { !app.isEmpty && tiles[$0].contains(app) }
        let anchor: Int
        if matches.contains(active) {
            anchor = active
        } else if let recentMatch = recent.first(where: { matches.contains($0) }) {
            anchor = recentMatch
        } else if let firstMatch = matches.first {
            // Stable tie-break when focus history cannot distinguish siblings.
            anchor = firstMatch
        } else if visible.contains(active) {
            anchor = active
        } else {
            return nil
        }

        guard let position = visible.firstIndex(of: anchor) else { return nil }
        let edge: StripEdge
        if visible.count == 1 || (visible.count % 2 == 1 && position == visible.count / 2) {
            edge = .center
        } else if position < visible.count / 2 {
            edge = .left
        } else {
            edge = .right
        }

        let sameApp = matches.contains(anchor)
        // Inserting after the anchor displaces it left; before displaces it
        // right. Center uses opposite defaults for matching vs unrelated apps.
        var after = edge == .left || (edge == .center && sameApp)
        if !sameApp, !tiles[anchor].app.isEmpty {
            let neighbor = after ? anchor + 1 : anchor - 1
            if visible.contains(neighbor), tiles[neighbor].app == tiles[anchor].app {
                // Prefer the other edge when it avoids breaking an existing
                // group. If both edges split the group, keep the default.
                let other = after ? anchor - 1 : anchor + 1
                if !visible.contains(other) || tiles[other].app != tiles[anchor].app {
                    after.toggle()
                }
            }
        }
        return StripInsertion(index: anchor + (after ? 1 : 0), anchor: anchor, edge: edge)
    }
}
