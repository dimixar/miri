import CoreGraphics
import Foundation

extension Miri {
    /// Use virtual slots before parking or animation transforms. A sliver must
    /// never become an app match just because its parked frame is on screen.
    func stripSnapshot(in workspace: Workspace, viewport: CGRect, recent: [UUID]) -> StripSnapshot {
        let metrics = stripMetrics(for: workspace, viewport: viewport)
        let offset = LayoutEngine.resolveScrollOffset(metrics: metrics, activeColumn: workspace.activeColumn,
            viewport: viewport, focusAlignment: focusAlignment, preferredScrollOffset: workspace.scrollOffset)
        let tiles = workspace.columns.enumerated().map { index, column in
            StripSnapshot.Tile(
                id: column.id,
                app: column.activeWindow?.placementApp ?? "",
                x: metrics.origins[index] - offset,
                width: metrics.widths[index],
                otherApps: Set(column.windows.indices.filter { $0 != column.activeRow }.map { column.windows[$0].placementApp })
            )
        }
        // Count the unparked visual window, not any clipped part of the gap
        // surrounding it. Pin coordinates themselves stay in strip units.
        let settings = LayoutEngineSettings(focusAlignment: focusAlignment, innerGap: innerGap,
            parkedSliverWidth: parkedSliverWidth, physicalPixelScale: 1 / points(forPhysicalPixels: 1, in: viewport))
        let visible = tiles.indices.filter { index in
            let tile = tiles[index]
            let slot = CGRect(x: viewport.minX + tile.x, y: viewport.minY, width: tile.width, height: viewport.height)
            let frame = LayoutEngine.visualFrame(slot, viewport: viewport, settings: settings)
            return frame.width > 0 && frame.minX >= viewport.minX && frame.maxX <= viewport.maxX
        }
        var recency: [Int] = []
        if !recent.isEmpty {
            let indices = Dictionary(tiles.enumerated().map { ($1.id, $0) }, uniquingKeysWith: min)
            var seen = Set<Int>()
            recency = recent.compactMap { id in
                guard let index = indices[id], seen.insert(index).inserted else { return nil }
                return index
            }
        }
        return StripSnapshot(
            tiles: tiles,
            active: workspace.activeColumn,
            visible: visible,
            recent: recency,
            viewportWidth: viewport.width,
            offset: offset
        )
    }

    /// Resolve a structural mutation's camera through the same alignment policy
    /// as ordinary focus. Pinning proposes a camera; it cannot force clipping of
    /// the new focus or create an avoidable empty edge at the end of the strip.
    func placementOffset(
        in workspace: Workspace,
        viewport: CGRect,
        before: StripSnapshot,
        pin: StripPin,
        focus: Int
    ) -> CGFloat {
        let metrics = stripMetrics(for: workspace, viewport: viewport)
        guard viewport.width > 0, metrics.widths.indices.contains(focus) else { return 0 }
        var preferred = before.offset
        if let index = workspace.columns.firstIndex(where: { $0.id == pin.column }),
           before.tiles.indices.contains(pin.slot) {
            let slot = before.tiles[pin.slot]
            let width = metrics.widths[index]
            let targetX: CGFloat
            switch pin.edge {
            case .left: targetX = slot.x
            case .center: targetX = slot.x + (slot.width - width) / 2
            case .right: targetX = slot.x + slot.width - width
            }
            preferred = metrics.origins[index] - targetX
        }

        let contentWidth = (metrics.origins.last ?? 0) + (metrics.widths.last ?? 0)
        var lower: CGFloat = 0
        var upper = max(0, contentWidth - viewport.width)
        if focusAlignment == .centeredSmart {
            // Smart centering can legitimately expose space beyond a boundary.
            // Keep an existing allowance, but don't introduce a new empty edge
            // merely because the preferred source side ran out of windows.
            lower = min(0, before.offset)
            if let last = before.tiles.last {
                upper += max(0, before.viewportWidth - last.x - last.width)
            }
        }
        preferred = min(max(preferred, lower), upper)
        // A newly selected wide tile must not inherit a lone centered tile's
        // empty margins if a pair now fits (or stay at an edge if none fits).
        // Keep a surviving focus or an already-visible pair exactly in place.
        let focusID = workspace.columns[focus].id
        let sameFocus = before.tiles.indices.contains(before.active) && focusID == before.tiles[before.active].id
        // A visible survivor may inherit focus on removal. Don't recenter it
        // just because the replacement on the vacated side is too wide to fit.
        let survivingFocus = workspace.columns.count < before.tiles.count
            && before.visible.contains { before.tiles[$0].id == focusID }
        let tolerance = viewport.width * CGFloat.ulpOfOne * 8
        let paired = [focus - 1, focus + 1].contains { i in
            metrics.widths.indices.contains(i) && metrics.origins[i] >= preferred - tolerance
                && metrics.origins[i] + metrics.widths[i] <= preferred + viewport.width + tolerance
        }
        return LayoutEngine.resolveScrollOffset(
            metrics: metrics,
            activeColumn: focus,
            viewport: viewport,
            focusAlignment: focusAlignment,
            preferredScrollOffset: preferred,
            revealActiveColumn: true,
            preserveVisibleFocus: sameFocus || survivingFocus || paired
        )
    }
}
