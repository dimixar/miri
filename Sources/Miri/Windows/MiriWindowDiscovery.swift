import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

/// Immutable result of an AX enumeration. Reconciliation converts this into a
/// canonical `ManagedWindow` only when the logical model adopts the window.
struct DiscoveredWindowObservation {
    let element: AXUIElement
    let pid: pid_t
    let windowID: UInt32?
    let bundleID: String?
    let appName: String
    let title: String
}

private struct WindowDiscoverySnapshot {
    let observations: [DiscoveredWindowObservation]
    let unavailablePIDs: Set<pid_t>
    var stalePIDs: Set<pid_t> = []
}

private struct MissingWindowContext {
    let isFullScan: Bool
    let axEnumerationUnavailable: Bool
    let reason: String
}

private struct MissingWindowResult {
    let changed: Bool
    let removedActive: Bool
    let recoveredFocus: Bool
    let canSaveLogicalSpace: Bool
}

@MainActor
final class FullWindowDiscoveryAccumulator {
    let generation: UInt64
    let completion: (Bool) -> Void
    var remaining: Int
    var pendingPIDs: Set<pid_t>
    var observations: [DiscoveredWindowObservation] = []
    var unavailablePIDs = Set<pid_t>()
    private(set) var stalePIDs = Set<pid_t>()
    var finished = false

    init(generation: UInt64, pids: Set<pid_t>, completion: @escaping (Bool) -> Void) {
        self.generation = generation
        pendingPIDs = pids
        remaining = pids.count
        self.completion = completion
    }

    @discardableResult
    func recordCompletion(pid: pid_t) -> Bool {
        guard !finished, pendingPIDs.remove(pid) != nil else { return false }
        remaining -= 1
        if remaining == 0 { finished = true }
        return finished
    }

    /// An early PID can change again while we are still waiting for a slow
    /// sibling. Its old result must neither resurrect a minimize nor remove
    /// a window already admitted by a more recent focus read.
    func discardStaleResults(since generations: [pid_t: UInt64], using observation: WindowObservationController) {
        let stale = Set(generations.compactMap { pid, generation in
            observation.stateGeneration(for: pid) == generation ? nil : pid
        })
        guard !stale.isEmpty else { return }
        observations.removeAll { stale.contains($0.pid) }
        stalePIDs.formUnion(stale)
        unavailablePIDs.formUnion(stale)
    }

    func expirePendingPIDs() -> Set<pid_t> {
        guard !finished else { return [] }
        finished = true
        unavailablePIDs.formUnion(pendingPIDs)
        return pendingPIDs
    }
}

extension Miri {
    func applicationActivatedImplementation(_ app: NSRunningApplication) {
        guard appPhase == .running,
              sessionController.isLayoutTrackingAllowed else { return }
        debugLog("application activated app='\(app.localizedName ?? "pid \(app.processIdentifier)")' bundle='\(app.bundleIdentifier ?? "nil")' pid=\(app.processIdentifier)")

        // Do not put first-activation focus behind the multi-application
        // transient refresh barrier. A fresh focused-window result is safe to
        // adopt immediately; cached fallback is disabled here so an actual
        // dialog cannot reveal the app's previous managed window. Lifecycle
        // reconciliation remains gated by the completed transient refresh.
        if !windowManagement.observation.transientWindowActive {
            requestFocusedWindowAdoption(
                pid: app.processIdentifier,
                animateIfSameWorkspace: true,
                forceLayoutIfAlreadyFocused: true,
                allowCachedFallback: false,
                reason: "NSWorkspaceDidActivate:immediate"
            )
        }

        refreshTransientSystemWindowState { [weak self, weak app] in
            guard let self, let app else { return }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                self.finishApplicationActivationAfterTransientRefresh(app)
            } else {
                // The bounded transient refresh can outlive a quick visit to an
                // app that was hidden when Miri started. Lifecycle discovery
                // must still admit its newly shown windows even though focus
                // has since moved elsewhere.
                self.requestReconciliation(.application(
                    pid: app.processIdentifier,
                    adoptFocused: false,
                    source: .workspace,
                    reason: "NSWorkspaceDidActivate:post-transient-background"
                ))
            }
        }
    }

    func finishApplicationActivationAfterTransientRefresh(_ app: NSRunningApplication) {
        guard sessionController.isLayoutTrackingAllowed,
              !windowManagement.observation.transientWindowActive
        else { return }
        let previousPID = lastActivatedApplicationPID
        lastActivatedApplicationPID = app.processIdentifier

        if let previousPID, previousPID != app.processIdentifier {
            requestReconciliation(
                .application(
                    pid: previousPID,
                    adoptFocused: false,
                    source: .workspace,
                    reason: "NSWorkspaceDidActivate:previous-app"
                )
            )
        }

        windowManagement.observation.scheduleApplicationActivationSettled(app)
        guard !layoutController.isActive else { return }
        guard CFAbsoluteTimeGetCurrent() >= suppressFocusedWindowNotificationsUntil else {
            return
        }
        requestFocusedWindowAdoption(
            pid: app.processIdentifier,
            animateIfSameWorkspace: true,
            forceLayoutIfAlreadyFocused: true,
            reason: "NSWorkspaceDidActivate"
        )
    }

    func applicationActivationSettledImplementation(_ app: NSRunningApplication) {
        guard appPhase == .running,
              sessionController.isLayoutTrackingAllowed else { return }
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard frontmostPID == app.processIdentifier else {
            let frontmostDescription = frontmostPID.map(String.init) ?? "nil"
            debugLog(
                "activation settle ignored reason=stale-app pid=\(app.processIdentifier) frontmostPID=\(frontmostDescription)"
            )
            return
        }
        // The immediate focused read handles known windows and must re-project
        // even if this was already Miri's logical active column. The targeted
        // reconciliation remains frontmost-validated before adopting so a
        // newly discovered activation target is handled as well.
        requestFocusedWindowAdoption(
            pid: app.processIdentifier,
            animateIfSameWorkspace: true,
            forceLayoutIfAlreadyFocused: true,
            reason: "NSWorkspaceDidActivate:settle"
        )
        requestReconciliation(
            .application(
                pid: app.processIdentifier,
                adoptFocused: true,
                source: .workspace,
                reason: "NSWorkspaceDidActivate:settle"
            )
        )
    }

    func applicationLaunchedImplementation(_ app: NSRunningApplication) {
        windowManagement.observation.noteWindowStateChange(pid: app.processIdentifier)
        guard appPhase == .running,
              sessionController.isLayoutTrackingAllowed else {
            if (sessionController.isAwaitingRecoveryInteraction || appPhase == .sessionRecovering),
               app.activationPolicy == .regular {
                pendingSessionRecoveryLaunchedPIDs.insert(app.processIdentifier)
                debugLog("session recovery noted launched app pid=\(app.processIdentifier) bundle='\(app.bundleIdentifier ?? "nil")'")
            }
            return
        }
        beginAppLaunchSettling(for: app, reason: "NSWorkspaceDidLaunch")
    }

    func applicationTerminatedImplementation(_ app: NSRunningApplication) {
        if mouseInteractionController.session?.window.pid == app.processIdentifier {
            cancelMouseInteraction()
        }
        pendingSessionRecoveryLaunchedPIDs.remove(app.processIdentifier)
        finishAppLaunchSettling(
            pid: app.processIdentifier,
            reason: "NSWorkspaceDidTerminate",
            allowFutureLaunch: true
        )
        removeWindows(
            forPID: app.processIdentifier,
            applyLayout: appPhase == .running
                && sessionController.isLayoutTrackingAllowed
                && !axReconciliationShouldDefer
        )
        if appPhase == .running,
           sessionController.isLayoutTrackingAllowed,
           axReconciliationShouldDefer {
            requestReconciliation(
                .all(adoptFocused: true, source: .workspace, reason: "application-terminated")
            )
        }
    }

    func activeSpaceChangedImplementation() {
        cancelMouseInteraction()
        // A full scan started for the previous macOS Space must never apply
        // after the active-Space event. PID-local lifecycle events are handled
        // independently and do not invalidate healthy peers.
        fullWindowScanGeneration &+= 1
        windowManagement.observation.noteGlobalStateChange()
        guard appPhase == .running,
              sessionController.isLayoutTrackingAllowed else {
            return
        }
        if activeContextHasBufferedSourceWindows() {
            debugLog("skipping logical macOS space save during switch because active context has buffered source windows")
        } else {
            saveActiveLogicalSpaceContext()
        }
        windowManagement.beginLogicalSpaceSwitch()
        spaceChangeGeneration &+= 1
        debugLog("active macOS space changed generation=\(spaceChangeGeneration)")
        windowManagement.observation.scheduleReconciliation(
            .all(adoptFocused: true, source: .workspace, reason: "active-space-settle"),
            delay: 0.12
        )
    }

    func reconcileWindows(
        forPID pid: pid_t,
        adoptFocused: Bool,
        priority: AXOperationPriority = .normal
    ) {
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            debugLog("reconcile skipped reason=no-running-app pid=\(pid)")
            return
        }
        reconcileWindows(for: app, adoptFocused: adoptFocused, priority: priority)
    }

    func reconcileWindows(
        for app: NSRunningApplication,
        adoptFocused: Bool,
        priority: AXOperationPriority = .normal
    ) {
        guard sessionController.isLayoutTrackingAllowed else {
            return
        }
        guard !axReconciliationShouldDefer else {
            requestReconciliation(
                .application(
                    pid: app.processIdentifier,
                    adoptFocused: adoptFocused,
                    source: .accessibility,
                    reason: "reconcile-gate"
                )
            )
            return
        }
        guard app.activationPolicy == .regular else {
            debugLog("reconcile skipped reason=non-regular-app app='\(app.localizedName ?? "pid \(app.processIdentifier)")' bundle='\(app.bundleIdentifier ?? "nil")' pid=\(app.processIdentifier) activationPolicy=\(app.activationPolicy.rawValue)")
            return
        }
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            debugLog("reconcile skipped reason=self pid=\(app.processIdentifier)")
            return
        }
        if app.isHidden {
            windowManagement.observation.noteWindowStateChange(pid: app.processIdentifier)
            reconcileDiscoveredWindows(
                [],
                replacingPID: app.processIdentifier,
                layoutLockDelay: 0.02
            )
            return
        }
        guard !windowManagement.observation.transientWindowActive else {
            debugLog("reconcile skipped reason=transient-system-window-active app='\(app.localizedName ?? "pid \(app.processIdentifier)")' bundle='\(app.bundleIdentifier ?? "nil")' pid=\(app.processIdentifier)")
            return
        }

        startObservingApp(pid: app.processIdentifier)
        let pid = app.processIdentifier
        let stateGeneration = windowManagement.observation.stateGeneration(for: pid)
        let interactionGeneration = mouseInteractionController.generation
        let supplementalHandles = allWindows().filter { $0.pid == pid }.map {
            AXElementHandle(element: $0.element, pid: $0.pid, windowID: $0.windowID)
        }
        axOperations.readApplication(
            pid: pid,
            priority: priority,
            supplementalHandles: supplementalHandles,
            coalescingKey: "targeted-reconciliation:\(stateGeneration)",
            joinExisting: true
        ) { [weak self] result in
            guard let self,
                  self.sessionController.isLayoutTrackingAllowed,
                  NSRunningApplication(processIdentifier: pid) != nil
            else { return }
            guard stateGeneration == self.windowManagement.observation.stateGeneration(for: pid),
                  self.mouseInteractionController.generation == interactionGeneration else {
                self.debugLog("reconcile result discarded reason=stale-state pid=\(pid)")
                self.requestReconciliation(.application(
                    pid: pid,
                    adoptFocused: false,
                    source: .delayedProbe,
                    reason: "stale-async-reconcile"
                ))
                return
            }
            let mayAdoptFocused = adoptFocused
                && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            guard !self.axReconciliationShouldDefer else {
                self.requestReconciliation(.application(
                    pid: pid,
                    adoptFocused: mayAdoptFocused,
                    source: .accessibility,
                    reason: "async-reconcile-layout-active"
                ))
                return
            }
            guard result.disposition == .completed, let snapshot = result.value,
                  let liveApp = NSRunningApplication(processIdentifier: pid)
            else {
                self.debugLog("reconcile ax-windows unavailable app='\(app.localizedName ?? "pid \(pid)")' bundle='\(app.bundleIdentifier ?? "nil")' pid=\(pid)")
                self.removeVanishedWindows(
                    forPID: pid,
                    adoptFocused: mayAdoptFocused,
                    reason: "reconcile AXWindows unavailable"
                )
                return
            }
            guard !liveApp.isHidden else {
                self.windowManagement.observation.noteWindowStateChange(pid: pid)
                self.reconcileDiscoveredWindows(
                    [],
                    replacingPID: pid,
                    layoutLockDelay: 0.02
                )
                return
            }
            let observations = self.discoveredWindows(from: snapshot, app: liveApp)
            let discovered = self.canonicalWindows(from: observations)
            // Activation can arrive while a minimized window is still absent
            // from the model. Re-read focus after discovery, even if a passive
            // scan got here first. Never activate a background application.
            let returning = self.hasFrontmostReturn(in: discovered)
            let changed = self.reconcileDiscoveredWindows(
                discovered,
                replacingPID: pid,
                layoutLockDelay: 0.08,
                applyLayout: !mayAdoptFocused && !returning,
                enumerationComplete: snapshot.enumerationComplete
            )
            if mayAdoptFocused || returning {
                self.requestFocusedWindowAdoption(
                    pid: pid,
                    applyLayout: false,
                    animateIfSameWorkspace: true,
                    forceLayoutIfAlreadyFocused: returning,
                    allowCachedFallback: !returning,
                    reason: "targeted-reconciliation"
                ) { [weak self] adopted in
                    guard let self else { return }
                    if returning && !adopted {
                        self.windowManagement.observation.scheduleFocusedWindowProbe(reason: "window-return")
                    }
                    if changed || adopted {
                        // Activation reconciliation is also a projection
                        // barrier: the focused window may already be Miri's
                        // logical column while its physical column is parked.
                        self.projectLayout(focusActiveWindow: false, layoutLockDelay: 0.08)
                    }
                }
            }
        }
    }

    private func hasFrontmostReturn(in discovered: [ManagedWindow]) -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        let pending = tiledWindows().filter { $0.pid == pid && $0.pendingTemporaryRemoval }
        return discovered.contains { found in
            found.pid == pid && (temporaryPlacements.contains(found.element)
                || pending.contains { sameWindow($0.element, found.element) })
        }
    }

    func removeVanishedWindows(forPID pid: pid_t, adoptFocused: Bool, reason: String) {
        let missing = allWindows().filter { $0.pid == pid }
        let result = reconcileMissingWindows(missing) { _ in
            MissingWindowContext(isFullScan: false, axEnumerationUnavailable: true, reason: reason)
        }
        if result.changed {
            projectLayout(focusActiveWindow: adoptFocused || result.removedActive, layoutLockDelay: 0.02)
            saveActiveLogicalSpaceContext()
        }
    }

    @discardableResult
    func reconcileDiscoveredWindows(
        _ discovered: [ManagedWindow],
        replacingPID pid: pid_t,
        layoutLockDelay: TimeInterval,
        applyLayout: Bool = true,
        enumerationComplete: Bool = true
    ) -> Bool {
        // A focused remembered fullscreen window may already be represented by
        // a normal post-exit snapshot. Restore it before consulting the guard;
        // otherwise the guard suppresses the only reconciliation capable of
        // clearing its remembered state until focus moves to a neighbor.
        var changed = restoreExitedFullscreenOSWindows(discovered: discovered)
        if let fullscreenState = focusedRememberedFullscreenOSWindowState() {
            enforceRememberedFullscreenOSWorkspaceIfNeeded(fullscreenState)
            debugLog("skipping app reconciliation while focused on remembered fullscreen app='\(fullscreenState.appName)' bundle='\(fullscreenState.bundleID ?? "nil")'")
            return changed
        }

        for found in discovered {
            noteAppLaunchSettlingWindowObserved(found)
        }

        let missing = allWindows().filter { window in
            enumerationComplete && window.pid == pid && !discovered.contains { sameWindow($0.element, window.element) }
        }
        let result = reconcileMissingWindows(missing) { _ in
            MissingWindowContext(isFullScan: false, axEnumerationUnavailable: false, reason: "valid-ax-enumeration")
        }
        changed = result.changed || changed
        let shouldSaveLogicalSpaceContext = result.canSaveLogicalSpace

        for found in discovered {
            changed = upsertDiscoveredWindow(found) || changed
        }

        reconcileWorkspaceCapacity()
        if changed, applyLayout {
            projectLayout(focusActiveWindow: result.recoveredFocus, layoutLockDelay: layoutLockDelay)
        }
        if changed && shouldSaveLogicalSpaceContext {
            saveActiveLogicalSpaceContext()
        }
        return changed
    }

    /// A fast minimize/restore or hide/show can complete while layout is locked.
    /// A positive scan then contains the very same AX identity, not a missing
    /// window. Finish the observed removal before treating it as an appearance.
    private func finishDeferredRemoval(of window: ManagedWindow) {
        let batch = tiledWindows().filter { $0.pid == window.pid && $0.pendingTemporaryRemoval }
        for item in batch {
            item.pendingTemporaryRemoval = false
            rememberMinimizedWindowState(item)
        }
        removeStripWindows(batch, temporary: Set(batch.map(ObjectIdentifier.init)))
    }

    @discardableResult
    func upsertDiscoveredWindow(_ found: ManagedWindow, liveInsertion: Bool = true) -> Bool {
        let known = allWindows().first(where: { sameWindow($0.element, found.element) })
        if let known, known.pendingTemporaryRemoval, liveInsertion {
            finishDeferredRemoval(of: known)
        } else if let existing = known {
            existing.pendingTemporaryRemoval = false
            windowManagement.clearPendingFullscreenOSTransition(for: ObjectIdentifier(existing))
            consumeBufferedWindowIfNeeded(existing)
            let previousBehavior = behavior(for: existing)
            let metadataChanged = existing.title != found.title
                || existing.appName != found.appName
                || existing.bundleID != found.bundleID
            let windowIDEnriched = existing.windowID == nil && found.windowID != nil
            existing.title = found.title
            existing.appName = found.appName
            existing.bundleID = found.bundleID
            if windowIDEnriched { existing.windowID = found.windowID }

            if metadataChanged || windowIDEnriched {
                notifyWorkspaceBarNeedsRefresh()
            }

            let nextBehavior = behavior(for: existing)
            if nextBehavior == .ignore {
                detachForTransfer(existing)
                return true
            }
            let shouldFloat = nextBehavior == .float
            let isFloating = windowManagement.floatingWindows.contains(where: { $0 === existing })
            guard previousBehavior != nextBehavior || shouldFloat != isFloating else {
                return windowIDEnriched
            }
            detachForTransfer(existing)
            if shouldFloat {
                insertFloatingWindow(existing, applyLayout: false)
            } else {
                insertNewWindow(existing, applyLayout: false, focusNewWindow: false, liveInsertion: false)
            }
            return true
        }

        let buffered = found.windowID.map { windowManagement.spaceBufferedWindows[$0] != nil } ?? false
        consumeBufferedWindowIfNeeded(found)
        windowManagement.restoreManualWindowState(to: found)
        if behavior(for: found) == .float {
            insertFloatingWindow(found, applyLayout: false)
        } else {
            if liveInsertion, !buffered,
               let columnID = temporaryPlacements.takeAppearingColumn(found, using: windowManagement) {
                windowManagement.forgetRemovedRow(found.element)
                insertNewWindow(found, applyLayout: false, focusNewWindow: false, columnID: columnID)
                return true
            }
            if restoreTemporaryPlacement(found) {
                windowManagement.forgetRemovedRow(found.element)
                return true
            }
            restoreMinimizedWindowStateIfAvailable(for: found)
            // Discovery mutates lifecycle state only. A separate current,
            // frontmost-validated focused-window read decides focus afterward.
            insertRestoredWindowNearFocused(
                found,
                applyLayout: false,
                focusNewWindow: false,
                liveInsertion: liveInsertion && !buffered
            )
        }
        return true
    }

    func removeWindows(forPID pid: pid_t, applyLayout: Bool = true) {
        let departing = windowManagement.logicalSpaceContexts.flatMap(\.workspaces).flatMap(\.windows).filter { $0.pid == pid }
        let removedFocus = activeWindow().map { $0.pid == pid && usesIntelligentPlacement(for: $0) } ?? false
        let cleanup = withStripRecovery(for: departing, globally: true) {
            windowManagement.removeGlobally(pid: pid)
        }
        for window in cleanup.removedWindows { layoutController.removeTracking(for: window) }
        reconcileWorkspaceCapacity()
        windowManagement.observation.removeApplication(pid: pid)
        if cleanup.changed, applyLayout {
            projectLayout(focusActiveWindow: removedFocus, layoutLockDelay: 0.08)
            saveActiveLogicalSpaceContext()
        } else if cleanup.changed {
            saveActiveLogicalSpaceContext()
            schedulePersistentLayoutSnapshotWrite()
            notifyWorkspaceBarNeedsRefresh()
        }
    }

    func rescanWindows(
        adoptFocused: Bool,
        source: ReconciliationIntent.Source,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        guard sessionController.isLayoutTrackingAllowed else {
            completion(false)
            return
        }
        guard !axReconciliationShouldDefer else {
            requestReconciliation(
                .all(adoptFocused: adoptFocused, source: .periodicTimer, reason: "rescan-gate")
            )
            completion(false)
            return
        }
        guard !windowManagement.observation.transientWindowActive else {
            completion(false)
            return
        }

        if let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            windowManagement.discardClosedManualWindows(liveWindowIDs: Set(windows.compactMap {
                ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value
            }))
        }
        fullWindowScanGeneration &+= 1
        let generation = fullWindowScanGeneration
        activeFullWindowScanGeneration = generation
        let finish: (Bool) -> Void = { [weak self] completed in
            if self?.activeFullWindowScanGeneration == generation {
                self?.activeFullWindowScanGeneration = nil
            }
            completion(completed)
        }
        let regularApps = NSWorkspace.shared.runningApplications
            .filter {
                $0.activationPolicy == .regular
                    && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
            }
            .sorted { $0.processIdentifier < $1.processIdentifier }
        // Hidden applications have no discoverable windows yet, but observing
        // them is what makes AXApplicationShown authoritative when they become
        // visible without an application launch.
        for app in regularApps {
            startObservingApp(pid: app.processIdentifier)
        }
        let apps = regularApps.filter { !$0.isHidden }
        let stateGenerations = Dictionary(uniqueKeysWithValues: regularApps.map {
            ($0.processIdentifier, windowManagement.observation.stateGeneration(for: $0.processIdentifier))
        })
        let accumulator = FullWindowDiscoveryAccumulator(
            generation: generation,
            pids: Set(apps.map(\.processIdentifier)),
            completion: finish
        )
        guard !apps.isEmpty else {
            completeRescanWindows(
                WindowDiscoverySnapshot(observations: [], unavailablePIDs: []),
                adoptFocused: adoptFocused, source: source,
                completion: finish
            )
            return
        }

        // Per-operation budgets prevent a worker from monopolizing a PID lane;
        // this outer barrier additionally guarantees session recovery can make
        // progress if an underlying call never returns at all.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak accumulator] in
            guard let self, let accumulator,
                  !accumulator.finished,
                  generation == self.fullWindowScanGeneration
            else { return }
            let expiredPIDs = accumulator.expirePendingPIDs()
            accumulator.discardStaleResults(since: stateGenerations, using: self.windowManagement.observation)
            self.debugLog("full rescan deadline exhausted unavailablePIDs=\(expiredPIDs.sorted())")
            self.completeRescanWindows(
                WindowDiscoverySnapshot(
                    observations: accumulator.observations,
                    unavailablePIDs: accumulator.unavailablePIDs,
                    stalePIDs: accumulator.stalePIDs
                ),
                adoptFocused: adoptFocused, source: source,
                completion: accumulator.completion
            )
        }

        for app in apps {
            let pid = app.processIdentifier
            let supplementalHandles = allWindows().filter { $0.pid == pid }.map {
                AXElementHandle(element: $0.element, pid: $0.pid, windowID: $0.windowID)
            }
            axOperations.readApplication(
                pid: pid,
                priority: .normal,
                supplementalHandles: supplementalHandles,
                coalescingKey: "full-reconciliation"
            ) { [weak self] result in
                guard let self,
                      !accumulator.finished,
                      generation == self.fullWindowScanGeneration,
                      accumulator.generation == generation
                else { return }

                if let liveApp = NSRunningApplication(processIdentifier: pid),
                   !liveApp.isTerminated,
                   !liveApp.isHidden
                {
                    let expectedState = stateGenerations[pid] ?? 0
                    if expectedState != self.windowManagement.observation.stateGeneration(for: pid) {
                        // Preserve only this PID. An unrelated noisy app must
                        // not invalidate healthy results or restart the scan.
                        accumulator.unavailablePIDs.insert(pid)
                        self.debugLog("full rescan pid result discarded reason=stale-state pid=\(pid)")
                    } else if result.disposition == .completed, let snapshot = result.value {
                        accumulator.observations.append(contentsOf: self.discoveredWindows(
                            from: snapshot,
                            app: liveApp
                        ))
                        if !snapshot.enumerationComplete {
                            accumulator.unavailablePIDs.insert(pid)
                        }
                    } else {
                        accumulator.unavailablePIDs.insert(pid)
                    }
                }
                // A PID that terminated or became hidden during the scan is
                // intentionally absent and can be reconciled as unavailable=false.
                guard accumulator.recordCompletion(pid: pid) else { return }
                accumulator.discardStaleResults(since: stateGenerations, using: self.windowManagement.observation)
                self.completeRescanWindows(
                    WindowDiscoverySnapshot(
                        observations: accumulator.observations,
                        unavailablePIDs: accumulator.unavailablePIDs,
                        stalePIDs: accumulator.stalePIDs
                    ),
                    adoptFocused: adoptFocused, source: source,
                    completion: accumulator.completion
                )
            }
        }
    }

    private func completeRescanWindows(
        _ discovery: WindowDiscoverySnapshot,
        adoptFocused: Bool,
        source: ReconciliationIntent.Source,
        completion: @escaping (Bool) -> Void
    ) {
        guard sessionController.isLayoutTrackingAllowed else {
            completion(false)
            return
        }
        guard !layoutController.isActive else {
            requestReconciliation(.all(
                adoptFocused: adoptFocused,
                source: .accessibility,
                reason: "async-full-rescan-layout-active"
            ))
            completion(false)
            return
        }

        let discovered = canonicalWindows(from: discovery.observations)
        for pid in discovery.unavailablePIDs.subtracting(discovery.stalePIDs) {
            if let app = NSRunningApplication(processIdentifier: pid) {
                // Bounded full reads can intentionally return partial progress.
                // Reuse the launch-settling retry window so a large healthy app
                // continues from its rotating cursor without creating an
                // unbounded permanent retry loop for a truly hung process.
                beginAppLaunchSettling(for: app, reason: "full-rescan-partial")
            }
        }
        // Unavailable windows are lifecycle-preserved below, but they are not
        // evidence of visibility on the current macOS Space. Include them only
        // in transient-disappearance heuristics, never in Space signatures.
        let stabilityDiscovered = discovered + allWindows().filter { window in
            discovery.unavailablePIDs.contains(window.pid)
                && !discovered.contains { sameWindow($0.element, window.element) }
        }
        for found in discovered {
            noteAppLaunchSettlingWindowObserved(found)
        }
        let restoredPersistentLogicalSpace = restorePersistentLogicalSpaceContextsIfNeeded(
            discovered: discovered,
            preservedWindows: stabilityDiscovered,
            finalizeLayoutRestore: discovery.unavailablePIDs.isEmpty
        )
        let restoredFullscreenExit = restoreExitedFullscreenOSWindows(discovered: discovered)
        if let fullscreenState = focusedRememberedFullscreenOSWindowState() {
            enforceRememberedFullscreenOSWorkspaceIfNeeded(fullscreenState)
            debugLog("skipping rescan mutations while focused on remembered fullscreen app='\(fullscreenState.appName)' bundle='\(fullscreenState.bundleID ?? "nil")' workspace=\(fullscreenState.workspace + 1)")
            completion(true)
            return
        }
        if likelyFullscreenExitSettle(discovered: stabilityDiscovered) {
            debugLog("freezing logical macOS space during fullscreen settle visible=0 known=\(currentLogicalSpaceSignature().count)")
            windowManagement.observation.scheduleReconciliation(
                .all(adoptFocused: true, source: .delayedProbe, reason: "fullscreen-exit-settle"),
                delay: 0.25
            )
            completion(false)
            return
        }

        if windowManagement.pendingLogicalSpaceSwitch,
           discovered.isEmpty,
           !discovery.unavailablePIDs.isEmpty
        {
            debugLog("deferring logical macOS space switch reason=no-authoritative-visible-windows unavailablePIDs=\(discovery.unavailablePIDs.sorted())")
            windowManagement.observation.scheduleReconciliation(
                .all(adoptFocused: true, source: .delayedProbe, reason: "active-space-unavailable"),
                delay: 0.25
            )
            completion(false)
            return
        }

        let switchedLogicalSpace = handlePendingLogicalSpaceSwitch(discovered: discovered)
        var changed = switchedLogicalSpace
            || restoredPersistentLogicalSpace
            || restoredFullscreenExit

        if likelyBulkTransientDisappearance(discovered: stabilityDiscovered) {
            debugLog("freezing logical macOS space during bulk transient disappearance visible=\(discoveredSignature(discovered).count) known=\(currentLogicalSpaceSignature().count)")
            windowManagement.observation.scheduleReconciliation(
                .all(adoptFocused: true, source: .delayedProbe, reason: "bulk-disappearance-settle"),
                delay: 0.25
            )
            completion(false)
            return
        }

        let missing = allWindows().filter { window in
            !discovery.stalePIDs.contains(window.pid) && !discovered.contains { sameWindow($0.element, window.element) }
        }
        let result = reconcileMissingWindows(missing) { window in
            MissingWindowContext(isFullScan: true, axEnumerationUnavailable: discovery.unavailablePIDs.contains(window.pid),
                                 reason: "full-rescan")
        }
        changed = result.changed || changed
        let shouldSaveLogicalSpaceContext = result.canSaveLogicalSpace

        // A startup/Space rebuild is not a sequence of user opens. None of
        // its partially rebuilt views should become an insertion return point.
        let liveInsertion = !switchedLogicalSpace && !restoredPersistentLogicalSpace && !tiledWindows().isEmpty
        let returning = liveInsertion && hasFrontmostReturn(in: discovered)
        for found in discovered {
            changed = upsertDiscoveredWindow(found, liveInsertion: liveInsertion) || changed
        }

        let restoredPersistentLayout = applyPersistentLayoutSnapshotIfNeeded(
            finalize: discovery.unavailablePIDs.isEmpty
        )
        reconcileWorkspaceCapacity()

        if adoptFocused || returning {
            let layoutDelay = restoredPersistentLayout ? 0.4 : 0.08
            if fullscreenSpaceChangeGuardIsActive() {
                enforceFullscreenSpaceGuardWorkspace()
                projectLayout(focusActiveWindow: false, layoutLockDelay: layoutDelay)
            } else {
                // Restore the pre-async ordering: adopt the authoritative focus
                // into the model first, then perform one projection. Projecting
                // before the read parks windows and queues same-PID frame writes
                // ahead of the focus query.
                let focusRequestGeneration = focusStateGeneration
                let scanGeneration = fullWindowScanGeneration
                let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let frontmostUnavailable = frontmostPID.map(discovery.unavailablePIDs.contains) == true
                requestFocusedWindowAdoption(
                    pid: frontmostPID,
                    applyLayout: false,
                    animateIfSameWorkspace: false,
                    forceLayoutIfAlreadyFocused: returning,
                    allowCachedFallback: !returning,
                    reason: "full-reconciliation"
                ) { [weak self] adopted in
                    guard let self,
                          scanGeneration == self.fullWindowScanGeneration,
                          self.sessionController.isLayoutTrackingAllowed
                    else {
                        completion(false)
                        return
                    }
                    if returning && !adopted {
                        self.windowManagement.observation.scheduleFocusedWindowProbe(reason: "window-return")
                    }
                    let restoredPersistentFocus = !returning && !adopted
                        && self.focusStateGeneration == focusRequestGeneration
                        && frontmostPID == NSWorkspace.shared.frontmostApplication?.processIdentifier
                        && self.restorePersistentFocusedWindow(for: source)
                    // A click can start a scan before the returning window is
                    // enumerable. Don't reapply the previous strip or lock out
                    // the restore probe when that scan has nothing new to show.
                    let awaitingFocus = !adopted && source != .startup && source != .sessionRecovery
                        && (frontmostUnavailable || frontmostPID.map { self.axOperations.isCircuitOpen(pid: $0) } == true)
                    if !awaitingFocus || changed || restoredPersistentLayout {
                        self.projectLayout(
                            focusActiveWindow: restoredPersistentFocus,
                            layoutLockDelay: layoutDelay
                        )
                    } else {
                        self.debugLog("full scan preserved strip reason=frontmost-unavailable source=\(source.rawValue)")
                    }
                    if shouldSaveLogicalSpaceContext {
                        self.saveActiveLogicalSpaceContext()
                    }
                    completion(true)
                }
                return
            }
        } else if changed || restoredPersistentLayout {
            let recoverFocus = result.recoveredFocus && liveInsertion && !restoredPersistentLayout
            projectLayout(focusActiveWindow: recoverFocus, layoutLockDelay: restoredPersistentLayout ? 0.4 : 0.08)
        }
        if shouldSaveLogicalSpaceContext {
            saveActiveLogicalSpaceContext()
        }
        completion(true)
    }

    private func missingWindowDisposition(
        _ window: ManagedWindow,
        context: MissingWindowContext
    ) -> MissingWindowDisposition {
        let now = CFAbsoluteTimeGetCurrent()
        let identity = ObjectIdentifier(window)
        let runningApp = NSRunningApplication(processIdentifier: window.pid)
        let temporarilyHidden = runningApp?.isHidden == true || window.isMinimized || window.pendingTemporaryRemoval
        let pendingFullscreenWithinGrace = windowManagement
            .pendingFullscreenOSTransition(for: identity)
            .map { now - $0 < fullscreenTransitionGrace } == true
        let hasCGInfo = windowHasCGInfo(window)
        let fullscreen = window.fullscreenOS
        let behaviorIsIgnored = behavior(for: window) == .ignore
        let fullscreenGuardActive = now < fullscreenTransitionGuardUntil
        let appearsInUnknownSpace = !temporarilyHidden && windowAppearsInUnknownSpace(window)
        let eligibleForLaunchDeferral = !(context.axEnumerationUnavailable && hasCGInfo)
            && !fullscreen
            && !pendingFullscreenWithinGrace
            && !(context.isFullScan
                && runningApp != nil
                && !temporarilyHidden
                && !behaviorIsIgnored
                && fullscreenGuardActive)
            && !appearsInUnknownSpace
            && !temporarilyHidden
        let launchRemovalDeferred = eligibleForLaunchDeferral
            && shouldDeferMissingWindowRemovalDuringAppLaunchSettling(
                window,
                reason: context.reason
            )
        return windowManagement.classifyMissingWindow(MissingWindowFacts(
            axEnumerationUnavailable: context.axEnumerationUnavailable,
            hasCGInfo: hasCGInfo,
            fullscreenOS: fullscreen,
            pendingFullscreenWithinGrace: pendingFullscreenWithinGrace,
            isFullScan: context.isFullScan,
            runningApplicationExists: runningApp != nil,
            temporarilyHidden: temporarilyHidden,
            behaviorIsIgnored: behaviorIsIgnored,
            fullscreenGuardActive: fullscreenGuardActive,
            appearsInUnknownSpace: appearsInUnknownSpace,
            launchRemovalDeferred: launchRemovalDeferred
        ))
    }

    /// Classify before mutating: every member of a hidden app must remember
    /// the same original strip, independent of enumeration order.
    private func reconcileMissingWindows(
        _ missing: [ManagedWindow], context: (ManagedWindow) -> MissingWindowContext
    ) -> MissingWindowResult {
        let active = activeWindow()
        var removals: [ManagedWindow] = []
        var temporary = Set<ObjectIdentifier>()
        var fullscreen: [ManagedWindow] = []
        var buffered: [ManagedWindow] = []
        for window in missing {
            let facts = context(window)
            let identity = ObjectIdentifier(window)
            switch missingWindowDisposition(window, context: facts) {
            case .preserveCGVisible, .preserveLaunchSettling, .preservePendingFullscreen:
                continue
            case .preserveFullscreenGuard:
                windowManagement.clearPendingFullscreenOSTransition(for: identity)
            case .moveToFullscreenState:
                windowManagement.clearPendingFullscreenOSTransition(for: identity)
                fullscreenTransitionGuardUntil = max(fullscreenTransitionGuardUntil,
                    CFAbsoluteTimeGetCurrent() + fullscreenTransitionGrace)
                rememberFullscreenOSWindowState(window)
                fullscreen.append(window)
            case .bufferUnknownSpace:
                buffered.append(window)
            case .remove(let rememberMinimized):
                window.pendingTemporaryRemoval = false
                if rememberMinimized {
                    rememberMinimizedWindowState(window)
                    temporary.insert(identity)
                }
                removals.append(window)
                debugLog("removing missing window reason=\(facts.reason) fullScan=\(facts.isFullScan) pid=\(window.pid) title='\(window.title)'")
            }
        }

        removeStripWindows(removals, temporary: temporary)
        for window in removals where !temporary.contains(ObjectIdentifier(window)) {
            windowManagement.forgetRemovedRow(window.element)
        }
        for window in fullscreen { detachWindow(window, preferRightFocus: true) }
        for window in buffered { _ = bufferWindowInUnknownSpaceIfNeeded(window) }
        if !fullscreen.isEmpty { reconcileWorkspaceCapacity() }
        let removed = removals + fullscreen + buffered
        let recovered = removals.contains { $0 === active && usesIntelligentPlacement(for: $0) }
        return MissingWindowResult(changed: !removed.isEmpty, removedActive: removed.contains { $0 === active },
                                   recoveredFocus: recovered, canSaveLogicalSpace: buffered.isEmpty)
    }

    func discoveredWindows(
        from snapshot: AXApplicationReadSnapshot,
        app: NSRunningApplication
    ) -> [DiscoveredWindowObservation] {
        let pid = snapshot.pid
        let windowSnapshots = snapshot.windows.filter { $0.role == kAXWindowRole }
        let knownWindows = allWindows().filter { $0.pid == pid }
        for windowSnapshot in windowSnapshots + snapshot.supplementalWindows {
            if let known = knownWindows.first(where: {
                sameWindow($0.element, windowSnapshot.handle.element)
            }) {
                known.isMinimized = windowSnapshot.minimized == true
                known.fullscreenOS = windowSnapshot.fullscreenOS == true
            }
        }

        if snapshot.containsApplicationRoot, windowSnapshots.isEmpty {
            guard snapshot.enumerationComplete else { return [] }
            debugLog("ignoring malformed root-only ax-windows response app='\(app.localizedName ?? "pid \(pid)")' bundle='\(app.bundleIdentifier ?? "nil")' pid=\(pid)")
            return knownWindows.map(observationDescriptor)
        }

        var windows = windowSnapshots.compactMap {
            discoveredWindow(from: $0, app: app, source: "async-scan")
        }
        if snapshot.containsApplicationRoot, snapshot.enumerationComplete {
            for knownWindow in knownWindows where !windows.contains(where: {
                sameWindow($0.element, knownWindow.element)
            }) {
                windows.append(observationDescriptor(for: knownWindow))
            }
            debugLog("accepted windows from malformed mixed ax-windows response app='\(app.localizedName ?? "pid \(pid)")' bundle='\(app.bundleIdentifier ?? "nil")' pid=\(pid) reported=\(windowSnapshots.count) accepted=\(windows.count)")
        }
        return windows.sorted(by: observationSortOrder)
    }

    /// Use the same admission checks as enumeration. A focus read has no
    /// Space membership evidence, so leave transfers and rebuilds to scans.
    func focusedAppearance(from snapshot: AXWindowReadSnapshot, app: NSRunningApplication) -> ManagedWindow? {
        guard !app.isHidden, !app.isTerminated, !axReconciliationShouldDefer,
              !windowManagement.observation.transientWindowActive,
              !windowManagement.pendingLogicalSpaceSwitch,
              !persistenceController.needsLayoutRestore || persistenceController.layoutSnapshot == nil,
              persistenceController.logicalSpaceRestoreSnapshotIfNeeded() == nil,
              !windowManagement.spaceBufferedWindows.values.contains(where: { $0.window.pid == snapshot.handle.pid }),
              !windowManagement.fullscreenOSWindowStates.values.contains(where: { $0.pid == snapshot.handle.pid }),
              isManageableWindow(snapshot),
              let observation = discoveredWindow(from: snapshot, app: app, source: "focused-appearance"),
              let found = canonicalWindows(from: [observation]).first,
              behavior(for: found) == .tile, usesIntelligentPlacement(for: found)
        else { return nil }
        return found
    }

    func discoveredWindow(
        from snapshot: AXWindowReadSnapshot,
        app: NSRunningApplication,
        source: String
    ) -> DiscoveredWindowObservation? {
        let element = snapshot.handle.element
        logRawAXWindowIfNeeded(snapshot, app: app, source: source)
        noteFullscreenSpaceHelperIfNeeded(snapshot)
        guard snapshot.subrole != "AXUnknown",
              snapshot.minimized != true,
              snapshot.fullscreenOS != true,
              isManageableWindow(snapshot) || isKnownWindow(element) || isRememberedFullscreenOSWindow(element)
        else {
            return nil
        }

        let pid = snapshot.handle.pid
        let window = ManagedWindow(
            element: element,
            pid: pid,
            windowID: snapshot.handle.windowID,
            bundleID: app.bundleIdentifier,
            appName: app.localizedName ?? "pid \(pid)",
            title: snapshot.title
        )
        if !isKnownWindow(element), isLikelyTransientPopup(window, app: app, frame: snapshot.frame) {
            logTransientPopupIfNeeded(window, app: app, frame: snapshot.frame)
            return nil
        }
        if !isKnownWindow(element), isPictureInPictureWindow(window) {
            logIgnoredPictureInPictureIfNeeded(window, app: app, frame: snapshot.frame)
            return nil
        }
        guard behavior(for: window) != .ignore else { return nil }
        return observationDescriptor(for: window)
    }

    func isManageableWindow(_ snapshot: AXWindowReadSnapshot) -> Bool {
        guard snapshot.role == kAXWindowRole else { return false }
        if let subrole = snapshot.subrole, subrole != kAXStandardWindowSubrole { return false }
        guard let frame = snapshot.frame, frame.width >= 120, frame.height >= 80 else { return false }
        return snapshot.positionSettable && snapshot.sizeSettable
    }

    func noteFullscreenSpaceHelperIfNeeded(_ snapshot: AXWindowReadSnapshot) {
        guard snapshot.role == kAXWindowRole,
              snapshot.subrole == "AXUnknown",
              let frame = snapshot.frame,
              isLikelyFullscreenFrame(frame)
        else { return }
        beginFullscreenSpaceChangeGuard()
    }

    func canonicalWindows(from observations: [DiscoveredWindowObservation]) -> [ManagedWindow] {
        observations.sorted(by: observationSortOrder).map { observation in
            return ManagedWindow(
                element: observation.element,
                pid: observation.pid,
                windowID: observation.windowID,
                bundleID: observation.bundleID,
                appName: observation.appName,
                title: observation.title
            )
        }
    }

    func observationDescriptor(for window: ManagedWindow) -> DiscoveredWindowObservation {
        DiscoveredWindowObservation(
            element: window.element,
            pid: window.pid,
            windowID: window.windowID,
            bundleID: window.bundleID,
            appName: window.appName,
            title: window.title
        )
    }

    func observationSortOrder(
        _ lhs: DiscoveredWindowObservation,
        _ rhs: DiscoveredWindowObservation
    ) -> Bool {
        if lhs.pid != rhs.pid { return lhs.pid < rhs.pid }
        switch (lhs.windowID, rhs.windowID) {
        case let (left?, right?) where left != right: return left < right
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    func isRememberedFullscreenOSWindow(_ element: AXUIElement) -> Bool {
        windowManagement.fullscreenOSWindowStates.values.contains { sameWindow($0.element, element) }
    }

    func isLikelyFullscreenFrame(_ frame: CGRect) -> Bool {
        for screen in NSScreen.screens {
            let screenFrame = screen.frame
            let widthMatches = abs(frame.width - screenFrame.width) <= 4
            let heightMatches = abs(frame.height - screenFrame.height) <= 4
            let originMatches = abs(frame.minX - screenFrame.minX) <= 4 && abs(frame.minY - screenFrame.minY) <= 4
            if widthMatches && heightMatches && originMatches {
                return true
            }
        }

        let viewport = currentViewport()
        return frame.width >= viewport.width * 1.2 || frame.height >= viewport.height * 1.2
    }

    func isKnownWindow(_ element: AXUIElement) -> Bool {
        allWindows().contains { sameWindow($0.element, element) }
    }

}
