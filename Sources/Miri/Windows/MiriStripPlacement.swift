import Foundation

extension Miri {
    var temporaryPlacements: TemporaryStripPlacements { windowManagement.temporaryPlacements }

    func usesIntelligentPlacement(for window: ManagedWindow) -> Bool {
        (rule(for: window)?.openPosition ?? newWindowPosition) == .intelligent
    }

    func placementSnapshot(in workspace: Workspace, viewport: CGRect) -> StripSnapshot {
        workspace.stripMemory.noteFocus(in: workspace)
        return stripSnapshot(in: workspace, viewport: viewport, recent: workspace.stripMemory.recent)
    }

    func preserveWorkingPosition(in workspace: Workspace, viewport: CGRect, before: StripSnapshot) {
        guard before.tiles.indices.contains(before.active) else { return }
        let pin = StripPin(column: before.tiles[before.active].id, slot: before.active, edge: .left)
        let offset = placementOffset(in: workspace, viewport: viewport, before: before, pin: pin,
                                     focus: workspace.activeColumn)
        windowManagement.setScrollOffset(offset, in: workspace)
    }

    func restoreTemporaryPlacement(_ window: ManagedWindow) -> Bool {
        guard temporaryPlacements.contains(window.element) else { return false }
        let viewport = currentViewport()
        let original = temporaryPlacements.workspace(for: window.element, using: windowManagement)
        let before = original.map { placementSnapshot(in: $0, viewport: viewport) }
        guard temporaryPlacements.restore(window, using: windowManagement,
                                          capacity: configStore.effectiveConfig.rowsPerColumn ?? 1) else { return false }
        if let original, let before, original.windows.contains(where: { $0 === window }) {
            preserveWorkingPosition(in: original, viewport: viewport, before: before)
            let after = stripSnapshot(in: original, viewport: viewport, recent: [])
            original.stripMemory.didRestoreRow(window, in: original, strip: after, alignment: focusAlignment)
        }
        return true
    }

    /// Compute one decision per affected workspace, even if a PID has windows
    /// on multiple Spaces. Row-only changes do not leave a horizontal hole.
    func withStripRecovery<Result>(for windows: [ManagedWindow], globally: Bool = false,
                                   mutate: () -> Result) -> Result {
        guard !windows.isEmpty else { return mutate() }
        let ids = Set(windows.map(ObjectIdentifier.init))
        if let active = activeWindow(), ids.contains(ObjectIdentifier(active)), usesIntelligentPlacement(for: active) {
            // A focused-window read begun before this removal must not undo
            // the recovered focus when its asynchronous response arrives.
            focusStateGeneration &+= 1
        }
        let workspaces = globally ? windowManagement.logicalSpaceContexts.flatMap(\.workspaces) : windowManagement.workspaces
        var recoveries: [(Workspace, StripSnapshot, StripRemoval)] = []
        let viewport = currentViewport()
        for workspace in workspaces {
            guard windowManagement.fullscreenState(in: workspace) == .off,
                  workspace.windows.contains(where: { ids.contains(ObjectIdentifier($0)) && usesIntelligentPlacement(for: $0) })
            else { continue }
            let before = placementSnapshot(in: workspace, viewport: viewport)
            let removed = Set(workspace.columns.indices.filter { index in
                workspace.columns[index].windows.allSatisfy { ids.contains(ObjectIdentifier($0)) }
            })
            let hint = workspace.stripMemory.takeRemovalHint(in: workspace, strip: before, removed: removed,
                                                             alignment: focusAlignment)
            if let plan = before.removal(of: removed, history: hint) {
                recoveries.append((workspace, before, plan))
            }
        }
        let result = mutate()
        for (workspace, before, plan) in recoveries {
            let target = before.tiles[plan.focus].id
            guard let focus = workspace.columns.firstIndex(where: { $0.id == target }) else { continue }
            windowManagement.setActiveColumn(focus, in: workspace)
            let offset = placementOffset(in: workspace, viewport: viewport, before: before,
                                         pin: plan.pin, focus: focus)
            windowManagement.setScrollOffset(offset, in: workspace)
            workspace.stripMemory.noteFocus(in: workspace)
        }
        return result
    }

    func removeStripWindows(_ windows: [ManagedWindow], preferRightFocus: Bool = false,
                            temporary: Set<ObjectIdentifier> = []) {
        guard !windows.isEmpty else { return }
        withStripRecovery(for: windows) {
            for window in windows {
                detachWindow(window, preferRightFocus: preferRightFocus || temporary.contains(ObjectIdentifier(window)))
            }
        }
        reconcileWorkspaceCapacity()
    }
}
