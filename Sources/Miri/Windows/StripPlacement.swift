import Foundation

/// Immutable, pre-mutation horizontal strip. Indices in decisions refer to this
/// order, even when several columns disappear in a single reconciliation.
struct StripSnapshot {
    struct Tile {
        let id: UUID
        let app: String
        let x: CGFloat // relative to viewport, not virtual strip origin
        let width: CGFloat
        var otherApps: Set<String> = [] // additional fully visible rows of a stacked column

        func contains(_ owner: String) -> Bool { app == owner || otherApps.contains(owner) }
    }

    let tiles: [Tile]
    let active: Int
    let visible: [Int]
    let recent: [Int] // most recently focused first
    let viewportWidth: CGFloat
    let offset: CGFloat
}

enum StripEdge { case left, center, right }

/// Pin a surviving column to its own former position, or a replacement to
/// the slot it inherits. The edge matters when the two widths differ.
struct StripPin {
    let column: UUID
    let slot: Int
    let edge: StripEdge
}

struct StripInsertion {
    let index: Int
    let anchor: Int
    let edge: StripEdge
}

struct StripHistoryHint {
    let focus: UUID
    let anchor: UUID
}

struct StripRemoval {
    let focus: Int
    let pin: StripPin
}
