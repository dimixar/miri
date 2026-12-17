import ApplicationServices
import CoreGraphics
import Foundation

extension Miri {
    func insertNewWindow(_ window: ManagedWindow, applyLayout: Bool = true,
                         focusNewWindow: Bool = true, liveInsertion: Bool = true, columnID: UUID = UUID()) {
        let workspace = targetWorkspace(for: window)
        workspace.clampFocus()

        let position = rule(for: window)?.openPosition ?? newWindowPosition
        if liveInsertion, position == .intelligent, !workspace.isEmpty, windowManagement.fullscreenState(in: workspace) == .off {
            let viewport = currentViewport()
            let before = placementSnapshot(in: workspace, viewport: viewport)
            if let plan = before.insertion(for: window.placementApp) {
                insertWindow(window, in: workspace, at: plan.index, applyLayout: false,
                             focusNewWindow: focusNewWindow, columnID: columnID)
                let pin = StripPin(column: columnID, slot: plan.anchor, edge: plan.edge)
                if focusNewWindow {
                    let desired = placementOffset(in: workspace, viewport: viewport, before: before, pin: pin, focus: plan.index)
                    windowManagement.setScrollOffset(desired, in: workspace)
                } else {
                    preserveWorkingPosition(in: workspace, viewport: viewport, before: before)
                }
                let after = stripSnapshot(in: workspace, viewport: viewport, recent: [])
                workspace.stripMemory.rememberInsertion(pin, in: workspace, before: before, after: after,
                    alignment: focusAlignment, focused: focusNewWindow)
                if applyLayout { projectLayout(focusActiveWindow: focusNewWindow) }
                return
            }
        }
        let insertionIndex = fallbackInsertionIndex(in: workspace, position: position)
        insertWindow(window, in: workspace, at: insertionIndex, applyLayout: applyLayout,
                     focusNewWindow: focusNewWindow, columnID: columnID)
    }

    func insertRestoredWindowNearFocused(
        _ window: ManagedWindow,
        applyLayout: Bool = true,
        focusNewWindow: Bool = false,
        liveInsertion: Bool = true
    ) {
        if windowManagement.restoreRemovedRow(window, focus: focusNewWindow, capacity: configStore.effectiveConfig.rowsPerColumn ?? 1)
            || windowManagement.restorePendingPersistentRow(window, identity: persistentIdentity(for:), focus: focusNewWindow, capacity: configStore.effectiveConfig.rowsPerColumn ?? 1) {
            if applyLayout { projectLayout(focusActiveWindow: focusNewWindow) }
            return
        }
        // New discoveries also reach this path. Only actual restores bypass
        // placement; discovery itself must not select a workspace.
        insertNewWindow(window, applyLayout: applyLayout, focusNewWindow: focusNewWindow, liveInsertion: liveInsertion)
    }

    func insertWindow(
        _ window: ManagedWindow,
        in workspace: Workspace,
        at insertionIndex: Int,
        applyLayout: Bool,
        focusNewWindow: Bool,
        columnID: UUID = UUID()
    ) {
        let completedEmptyWorkspaceProtection = windowManagement.emptyWorkspaceFocusAuthority === workspace
        _ = windowManagement.insert(window, in: workspace, at: insertionIndex, focus: focusNewWindow, columnID: columnID)
        if completedEmptyWorkspaceProtection {
            debugLog("empty workspace focus protection completed reason=window-inserted")
        }
        reconcileWorkspaceCapacity()
        if applyLayout {
            projectLayout(focusActiveWindow: focusNewWindow)
        }
    }

    func targetWorkspace(for window: ManagedWindow) -> Workspace {
        if let oneBased = rule(for: window)?.workspace {
            let index = max(0, oneBased - 1)
            ensureWorkspaceExists(index)
            return windowManagement.workspaces[index]
        }

        return activeWorkspaceObject() ?? windowManagement.workspaces[0]
    }

    func ensureWorkspaceExists(_ index: Int) {
        windowManagement.ensureWorkspaceExists(index)
    }

    private func fallbackInsertionIndex(in workspace: Workspace, position: NewWindowPosition) -> Int {
        guard !workspace.columns.isEmpty else {
            return 0
        }

        switch position {
        case .beforeActive:
            return min(max(workspace.activeColumn, 0), workspace.columns.count)
        case .afterActive, .intelligent:
            return min(max(workspace.activeColumn + 1, 0), workspace.columns.count)
        case .end:
            return workspace.columns.count
        }
    }

    func insertFloatingWindow(_ window: ManagedWindow, applyLayout: Bool = true) {
        _ = windowManagement.insertFloating(window)
        if applyLayout {
            projectLayout(focusActiveWindow: false)
        }
    }

    func removeWindow(_ window: ManagedWindow, preferRightFocus: Bool = false) {
        removeStripWindows([window], preferRightFocus: preferRightFocus)
    }

    // A transfer (fullscreen, floating or Space transition) isn't a close.
    func detachForTransfer(_ window: ManagedWindow, preferRightFocus: Bool = false) {
        detachWindow(window, preferRightFocus: preferRightFocus)
        reconcileWorkspaceCapacity()
    }

    func detachWindow(_ window: ManagedWindow, preferRightFocus: Bool) {
        if mouseInteractionController.session?.window === window {
            cancelMouseInteraction()
        }
        let id = ObjectIdentifier(window)
        layoutController.removeTracking(for: window)
        windowManagement.clearPendingFullscreenOSTransition(for: id)
        windowManagement.remove(window, preferRightFocus: preferRightFocus)
    }

    func rememberFullscreenOSWindowState(_ window: ManagedWindow) {
        guard let location = tiledWindowLocation(for: window.element) else {
            return
        }
        let workspace = location.workspace
        let leftWindow = location.columnIndex > 0 ? workspace.columns[location.columnIndex - 1].activeWindow : nil
        let rightWindow = location.columnIndex + 1 < workspace.columns.count ? workspace.columns[location.columnIndex + 1].activeWindow : nil
        let left = leftWindow.map(persistentIdentity(for:))
        let right = rightWindow.map(persistentIdentity(for:))
        let identity = persistentIdentity(for: window)
        windowManagement.rememberFullscreenOSState(FullscreenOSWindowState(
            identity: identity,
            element: window.element,
            pid: window.pid,
            windowID: window.windowID,
            bundleID: window.bundleID,
            appName: window.appName,
            title: window.title,
            workspace: location.workspaceIndex,
            column: location.columnIndex,
            leftNeighborID: leftWindow.map(ObjectIdentifier.init),
            rightNeighborID: rightWindow.map(ObjectIdentifier.init),
            leftNeighbor: left,
            rightNeighbor: right,
            widthRatio: widthRatio(for: window),
            wasActive: windowManagement.activeWorkspace == location.workspaceIndex
                && workspace.activeWindow === window,
            standaloneWidthRatio: window.manualWidthRatio
        ))
    }

    @discardableResult
    func restoreExitedFullscreenOSWindows(discovered: [ManagedWindow]) -> Bool {
        var restored = false
        for found in discovered {
            guard let state = windowManagement.takeFullscreenOSState(matching: { identity, state in
                sameWindow(state.element, found.element) || persistentIdentity(for: found) == identity
            }) else {
                continue
            }
            windowManagement.restoreManualWindowState(to: found)
            found.manualWidthRatio = state.standaloneWidthRatio
            insertRestoredFullscreenOSWindow(found, state: state)
            restored = true
        }
        return restored
    }

    func insertRestoredFullscreenOSWindow(_ window: ManagedWindow, state: FullscreenOSWindowState) {
        if windowManagement.restoreRemovedRow(window, focus: state.wasActive, capacity: configStore.effectiveConfig.rowsPerColumn ?? 1) { return }
        windowManagement.ensureWorkspaceExists(state.workspace)
        let workspaces = windowManagement.workspaces
        let workspace = workspaces[min(max(state.workspace, 0), workspaces.count - 1)]
        let index = restoredFullscreenOSInsertionIndex(in: workspace, state: state)
        insertWindow(window, in: workspace, at: index, applyLayout: false, focusNewWindow: state.wasActive)
    }

    func restoredFullscreenOSInsertionIndex(in workspace: Workspace, state: FullscreenOSWindowState) -> Int {
        let leftIndex = neighborIndex(id: state.leftNeighborID, identity: state.leftNeighbor, in: workspace)
        let rightIndex = neighborIndex(id: state.rightNeighborID, identity: state.rightNeighbor, in: workspace)
        if let leftIndex, let rightIndex, leftIndex < rightIndex {
            return rightIndex
        }
        if let leftIndex {
            return min(leftIndex + 1, workspace.columns.count)
        }
        if let rightIndex, state.leftNeighbor == nil {
            return rightIndex
        }
        if let rightIndex, rightIndex > 0 {
            return rightIndex
        }
        return workspace.columns.count
    }

    func neighborIndex(id: ObjectIdentifier?, identity: PersistentWindowIdentity?, in workspace: Workspace) -> Int? {
        if let id,
           let index = workspace.columns.firstIndex(where: { $0.windows.contains { ObjectIdentifier($0) == id } }) {
            return index
        }
        guard let identity else {
            return nil
        }
        if let exact = workspace.columns.firstIndex(where: { $0.windows.contains { persistentIdentity(for: $0) == identity } }) {
            return exact
        }
        if let bundleID = identity.bundleID,
           let bundle = workspace.columns.firstIndex(where: { $0.windows.contains { $0.bundleID == bundleID } }) {
            return bundle
        }
        return workspace.columns.firstIndex { $0.windows.contains { $0.appName.caseInsensitiveCompare(identity.appName) == .orderedSame } }
    }

    func rememberMinimizedWindowState(_ window: ManagedWindow) {
        guard let location = tiledWindowLocation(for: window.element) else {
            return
        }
        if usesIntelligentPlacement(for: window) {
            temporaryPlacements.remember(window, in: location.workspace, contextID: windowManagement.activeLogicalSpaceContextID,
                                         workspaceIndex: location.workspaceIndex, visibleWidthRatio: widthRatio(for: window))
            return
        }
        windowManagement.rememberMinimizedState(
            PersistentWindowState(
                identity: persistentIdentity(for: window),
                workspace: location.workspaceIndex,
                column: location.columnIndex,
                manualWidthRatio: widthRatio(for: window)
            ),
            pid: window.pid
        )
    }

    func restoreMinimizedWindowStateIfAvailable(for window: ManagedWindow) {
        let identity = persistentIdentity(for: window)
        guard let state = windowManagement.takeMinimizedState(identity: identity) else {
            return
        }
        windowManagement.setWidthRatio(state.manualWidthRatio, for: window)
    }

    func reconcileWorkspaceCapacity() {
        windowManagement.reconcileWorkspaceCapacity(minimumCount: minimumWorkspaceCount)
    }

}
