import ApplicationServices
import Foundation

/// Live-window state for minimize/hide, separate from placement history.
/// Never matches titles: two untitled windows must retain distinct positions.
@MainActor
final class TemporaryStripPlacements {
    private struct Placement {
        let element: AXUIElement
        let pid: pid_t
        let windowID: UInt32?
        let contextID: Int
        weak var workspace: Workspace?
        let workspaceIndex: Int?
        let columnID: UUID
        let columnIndex: Int
        let columnOrder: [UUID]
        let rows: [AXUIElement]
        let shares: [CGFloat]
        let columnWidth: CGFloat?
        let windowWidth: CGFloat?

        @MainActor
        func stackWorkspace(in management: WindowManagement) -> Workspace? {
            management.workspaces.first { workspace in
                workspace.columns.contains { $0.id == columnID }
            }
        }

        @MainActor
        func destination(in management: WindowManagement) -> Workspace? {
            // The first row may have appeared on another workspace.
            stackWorkspace(in: management) ?? management.workspaces.first { $0 === workspace }
        }
    }

    private var placements: [Placement] = []
    var isEmpty: Bool { placements.isEmpty }

    /// Call for every affected window before mutating any column in a batch.
    func remember(
        _ window: ManagedWindow,
        in workspace: Workspace,
        contextID: Int,
        workspaceIndex: Int? = nil,
        visibleWidthRatio: CGFloat? = nil
    ) {
        guard let columnIndex = workspace.columns.firstIndex(where: { column in
            column.windows.contains { CFEqual($0.element, window.element) }
        }) else { return }
        let column = workspace.columns[columnIndex]
        forget(window.element)
        placements.append(Placement(
            element: window.element,
            pid: window.pid,
            windowID: window.windowID,
            contextID: contextID,
            workspace: workspace,
            workspaceIndex: workspaceIndex,
            columnID: column.id,
            columnIndex: columnIndex,
            columnOrder: workspace.columns.map(\.id),
            rows: column.windows.map(\.element),
            shares: column.heightRatios,
            columnWidth: visibleWidthRatio ?? column.widthRatio,
            windowWidth: window.manualWidthRatio
        ))
    }

    /// A returning column is an appearance, not an instruction to scroll to
    /// its old neighbors. Keep its width and identity (other rows of a hidden
    /// stack may follow). If the column still exists, restore only the row.
    func takeAppearingColumn(_ window: ManagedWindow, using management: WindowManagement) -> UUID? {
        guard let index = placements.firstIndex(where: { CFEqual($0.element, window.element) }),
              placements[index].contextID == management.activeLogicalSpaceContextID else { return nil }
        let placement = placements[index]
        guard placement.stackWorkspace(in: management) == nil else { return nil }
        placements.remove(at: index)
        window.windowID = window.windowID ?? placement.windowID
        window.manualWidthRatio = placement.columnWidth ?? placement.windowWidth
        return placement.columnID
    }

    /// Does not activate the workspace or change surviving focus. The caller
    /// owns camera compensation and the eventual validated OS focus adoption.
    @discardableResult
    func restore(_ window: ManagedWindow, using management: WindowManagement, capacity: Int) -> Bool {
        guard let recordIndex = placements.firstIndex(where: { CFEqual($0.element, window.element) }),
              placements[recordIndex].contextID == management.activeLogicalSpaceContextID,
              !management.allWindows().contains(where: { CFEqual($0.element, window.element) })
        else { return false }
        let placement = placements[recordIndex]
        let workspace: Workspace
        if let destination = placement.destination(in: management) {
            workspace = destination
        } else if let index = placement.workspaceIndex, index >= 0 {
            // Capacity reconciliation may discard a now-empty background workspace.
            management.ensureWorkspaceExists(index)
            workspace = management.workspaces[index]
        } else {
            return false
        }
        let focused = workspace.activeWindow
        let column = workspace.columns.first(where: { $0.id == placement.columnID })
            ?? Column(windows: [], widthRatio: placement.columnWidth, id: placement.columnID)
        guard column.windows.count < min(max(capacity, 1), 3) else { return false }

        let oldRow = placement.rows.firstIndex(where: { CFEqual($0, window.element) }) ?? 0
        // Find the next surviving original row, not just the old numeric index.
        // This reconstructs the same order even if macOS reports unhide backwards.
        let row = column.windows.firstIndex { peer in
            guard let peerRow = placement.rows.firstIndex(where: { CFEqual($0, peer.element) }) else { return false }
            return peerRow > oldRow
        } ?? column.windows.count
        let activeRowElement = column.activeWindow?.element
        // Reserve the returning row's share relative to the original rows
        // already back. Keep the current proportions of surviving rows, even
        // when they were manually resized while this one was hidden.
        let weight = placement.shares[oldRow]
        let peers = column.windows.compactMap { peer in
            placement.rows.firstIndex { CFEqual($0, peer.element) }.map { placement.shares[$0] }
        }
        let share = peers.count == column.windows.count ? weight / (weight + peers.reduce(0, +)) : min(weight, 0.95)
        column.heightRatios = column.heightRatios.map { $0 * (1 - share) }
        column.windows.insert(window, at: row)
        column.heightRatios.insert(share, at: row)
        window.windowID = window.windowID ?? placement.windowID
        window.manualWidthRatio = placement.columnWidth ?? placement.windowWidth
        if let activeRowElement,
           let activeRow = column.windows.firstIndex(where: { CFEqual($0.element, activeRowElement) }) {
            column.activeRow = activeRow
        }
        column.normalize()
        if !workspace.columns.contains(where: { $0 === column }) {
            workspace.columns.insert(column, at: insertionIndex(for: placement, in: workspace))
        }
        if let focused,
           let active = workspace.columns.firstIndex(where: { $0.windows.contains { $0 === focused } }) {
            workspace.activeColumn = active
        }
        workspace.clampFocus()
        placements.remove(at: recordIndex)
        management.assertInvariants()
        return true
    }

    private func insertionIndex(for placement: Placement, in workspace: Workspace) -> Int {
        let right = placement.columnOrder.dropFirst(placement.columnIndex + 1)
        for id in right {
            if let index = workspace.columns.firstIndex(where: { $0.id == id }) { return index }
        }
        for id in placement.columnOrder.prefix(placement.columnIndex).reversed() {
            if let index = workspace.columns.firstIndex(where: { $0.id == id }) { return index + 1 }
        }
        return min(placement.columnIndex, workspace.columns.count)
    }

    /// A cached sibling (even the only managed window) cannot establish
    /// focus while another window of this app may be returning.
    func hasReturn(forPID pid: pid_t, contextID: Int) -> Bool {
        placements.contains { $0.pid == pid && $0.contextID == contextID }
    }

    func contains(_ element: AXUIElement) -> Bool {
        placements.contains { CFEqual($0.element, element) }
    }

    /// Nil if the original empty workspace has already been trimmed. Restore
    /// can still recreate its index when workspaceIndex was supplied to remember.
    func workspace(for element: AXUIElement, using management: WindowManagement) -> Workspace? {
        placements.first { CFEqual($0.element, element) }?.destination(in: management)
    }

    func forget(_ element: AXUIElement) {
        placements.removeAll { CFEqual($0.element, element) }
    }

    func forget(pid: pid_t) {
        placements.removeAll { $0.pid == pid }
    }
}
