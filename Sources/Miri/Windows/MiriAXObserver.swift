import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

extension Miri {
    var axReconciliationShouldDefer: Bool {
        layoutController.isActive || mouseInteractionController.isActive
    }

    func deferAXReconciliation(
        pid: pid_t,
        adoptFocused: Bool,
        needsFullRescan: Bool = false,
        reason: String
    ) {
        let intent: ReconciliationIntent
        if needsFullRescan || pid == 0 {
            intent = .all(
                adoptFocused: adoptFocused,
                source: .accessibility,
                reason: reason
            )
        } else {
            intent = .application(
                pid: pid,
                adoptFocused: adoptFocused,
                source: .accessibility,
                reason: reason
            )
        }
        requestReconciliation(intent)
    }

    func shouldRateLimitAXCreatedPlaceholderProbe(pid: pid_t) -> Bool {
        let cooldown = axCreatedPlaceholderProbeCooldown
        let result = windowManagement.observation.placeholderProbeIsRateLimited(
            pid: pid,
            cooldown: cooldown
        )
        if result.limited {
            debugLog(
                "ax created placeholder probe skipped reason=rate-limited pid=\(pid) cooldown=\(String(format: "%.1f", cooldown))s elapsed=\(String(format: "%.2f", result.elapsed ?? 0))s"
            )
            return true
        }
        return false
    }

    func handleAXCreatedNotification(
        _ element: AXUIElement,
        pid: pid_t,
        reason: String
    ) {
        if pid == 0 || isKnownWindow(element) {
            windowManagement.observation.noteWindowStateChange(pid: pid)
            scheduleAXCreationReconciliation(pid: pid, adoptFocused: true, reason: reason)
            return
        }
        let stateGeneration = windowManagement.observation.stateGeneration(for: pid)
        // Window-ID resolution uses a private synchronous AX call. Created
        // notifications may safely begin with pointer identity and enrich the
        // ID during a later application snapshot on this PID's worker lane.
        let handle = AXElementHandle(element: element, pid: pid, windowID: nil)
        axOperations.readWindow(handle: handle, priority: .background) { [weak self] result in
            guard let self else { return }
            guard stateGeneration == self.windowManagement.observation.stateGeneration(for: pid) else {
                self.scheduleAXCreationReconciliation(pid: pid, adoptFocused: true, reason: reason)
                return
            }
            guard result.disposition == .completed, let snapshot = result.value else {
                self.scheduleAXCreationReconciliation(pid: pid, adoptFocused: true, reason: reason)
                return
            }
            if self.isManageableWindow(snapshot) {
                self.windowManagement.observation.noteWindowStateChange(pid: pid)
                if !self.axReconciliationShouldDefer, !self.isKnownWindow(element),
                   NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                    self.requestFocusedWindowAdoption(pid: pid, allowCachedFallback: false, reason: reason)
                }
                self.scheduleAXCreationReconciliation(pid: pid, adoptFocused: true, reason: reason)
                return
            }
            let placeholder = snapshot.role == kAXWindowRole
                && (snapshot.subrole == nil || snapshot.subrole == kAXStandardWindowSubrole)
                && snapshot.minimized != true
                && snapshot.fullscreenOS != true
            guard placeholder else {
                self.debugLog("ax created ignored reason=unmanageable-created pid=\(pid) title='\(snapshot.title)' role=\(snapshot.role ?? "nil") subrole=\(snapshot.subrole ?? "nil") frame=\(snapshot.frame.map { String(describing: $0) } ?? "nil")")
                return
            }
            let knownWindowCount = self.allWindows().filter { $0.pid == pid }.count
            guard knownWindowCount > 0 else {
                self.windowManagement.observation.noteWindowStateChange(pid: pid)
                self.scheduleAXCreationReconciliation(pid: pid, adoptFocused: true, reason: reason)
                return
            }
            guard !self.shouldRateLimitAXCreatedPlaceholderProbe(pid: pid) else { return }
            self.windowManagement.observation.noteWindowStateChange(pid: pid)
            self.scheduleAXCreationReconciliation(
                pid: pid,
                adoptFocused: true,
                reason: "\(reason):placeholder-probe",
                delays: [0.12, 0.45]
            )
        }
    }

    func scheduleAXCreationReconciliation(
        pid: pid_t,
        adoptFocused: Bool,
        reason: String,
        delays overrideDelays: [TimeInterval]? = nil
    ) {
        guard pid != 0 else {
            deferAXReconciliation(pid: pid, adoptFocused: adoptFocused, needsFullRescan: true, reason: reason)
            return
        }
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            debugLog("ax creation reconciliation skipped reason=no-running-app source=\(reason) pid=\(pid)")
            return
        }
        guard app.activationPolicy == .regular else {
            debugLog("ax creation reconciliation skipped reason=non-regular-app source=\(reason) app='\(app.localizedName ?? "pid \(pid)")' bundle='\(app.bundleIdentifier ?? "nil")' pid=\(pid) activationPolicy=\(app.activationPolicy.rawValue)")
            return
        }

        let originalWindowCount = allWindows().filter { $0.pid == pid }.count
        let delays: [TimeInterval] = overrideDelays ?? (originalWindowCount == 0
            ? [0.12, 0.45, 1.0, 2.5, 5.0, 10.0, 20.0, 35.0]
            : [0.12, 0.45, 1.0, 2.5])
        debugLog("ax creation reconciliation scheduled reason=\(reason) pid=\(pid) knownWindows=\(originalWindowCount) attempts=\(delays.count)")
        windowManagement.observation.scheduleCreationReconciliation(
            pid: pid,
            adoptFocused: adoptFocused,
            sourceReason: reason,
            delays: delays
        )
    }

    @discardableResult
    func removeMiniaturizedWindowImmediately(_ element: AXUIElement, pid: pid_t, reason: String) -> Bool {
        guard let window = tiledWindow(for: element) else {
            return false
        }

        let wasActiveWindow = activeWindow().map { $0 === window } == true
        debugLog(
            "removing miniaturized window reason=\(reason) app='\(window.appName)' bundle='\(window.bundleID ?? "nil")' pid=\(window.pid) title='\(window.title)' id=\(window.windowID.map(String.init) ?? "nil")"
        )
        rememberMinimizedWindowState(window)
        removeWindow(window, preferRightFocus: true)
        projectLayout(focusActiveWindow: wasActiveWindow, layoutLockDelay: 0.02)
        saveActiveLogicalSpaceContext()
        return true
    }

    func requestFocusedWindowAdoption(
        pid: pid_t?,
        applyLayout: Bool = true,
        animateIfSameWorkspace: Bool = false,
        forceLayoutIfAlreadyFocused: Bool = false,
        allowCachedFallback: Bool = true,
        restoreFocusProbe: Bool = false,
        reason: String = "focus-adoption",
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        focusedWindowAdoptionGeneration &+= 1
        let adoptionGeneration = focusedWindowAdoptionGeneration
        guard let pid else {
            completion(false)
            return
        }
        let requestGeneration = focusStateGeneration
        let stateGeneration = windowManagement.observation.stateGeneration(for: pid)
        axOperations.readFocusedWindow(
            pid: pid,
            // An ordinary queued read must not cancel the one opportunity to
            // test responsiveness after macOS finishes restoring a window.
            coalescingKey: restoreFocusProbe ? "restore-focus" : "focus-adoption",
            restoreFocusProbe: restoreFocusProbe
        ) { [weak self] result in
            guard let self else { completion(false); return }
            if restoreFocusProbe, self.debugLogging {
                self.debugLog("restore focus probe pid=\(pid) reason=\(reason) disposition=\(result.disposition)")
            }
            if restoreFocusProbe, let delay = result.retryAfter, result.disposition == .failed {
                // The app really is still busy. Respect the shared backoff;
                // this follow-up is ordinary discovery, not another exception.
                self.windowManagement.observation.scheduleReconciliation(
                    .application(pid: pid, adoptFocused: true, source: .delayedProbe, reason: "restore-after-backoff"),
                    delay: delay
                )
            }
            guard adoptionGeneration == self.focusedWindowAdoptionGeneration,
                  requestGeneration == self.focusStateGeneration,
                  let frontmost = NSWorkspace.shared.frontmostApplication,
                  frontmost.processIdentifier == pid
            else {
                completion(false)
                return
            }
            if restoreFocusProbe && self.axReconciliationShouldDefer {
                self.deferAXReconciliation(pid: pid, adoptFocused: true, reason: reason)
                completion(false)
                return
            }
            let focusedElement: AXUIElement?
            let canUseCachedFallback = allowCachedFallback && !restoreFocusProbe
                && self.windowManagement.activeFullscreenState == .off
                && !self.temporaryPlacements.hasReturn(forPID: pid, contextID: self.windowManagement.activeLogicalSpaceContextID)
            if result.disposition == .completed,
               let current = result.value?.handle.element
            {
                focusedElement = current
            } else if canUseCachedFallback,
                      let cached = self.lastKnownFocusedElements[pid],
                      self.isKnownWindow(cached)
            {
                focusedElement = cached
                self.debugLog("focus adoption using cached identity reason=\(reason) pid=\(pid)")
            } else if canUseCachedFallback {
                let known = self.allWindows().filter { $0.pid == pid }
                focusedElement = known.count == 1 ? known[0].element : nil
                if focusedElement != nil {
                    self.debugLog("focus adoption using sole managed window reason=\(reason) pid=\(pid)")
                }
            } else {
                focusedElement = nil
            }
            guard let focusedElement else {
                completion(false)
                return
            }
            // An intervening lifecycle notification invalidates discovery from
            // this read, not ordinary focus on an already managed window.
            let canDiscover = frontmost.activationPolicy == .regular && self.appPhase == .running
                && self.sessionController.isLayoutTrackingAllowed && pid != ProcessInfo.processInfo.processIdentifier
                && stateGeneration == self.windowManagement.observation.stateGeneration(for: pid)
            let adopted = self.adoptFocusedElement(
                focusedElement,
                pid: pid,
                applyLayout: applyLayout,
                animateIfSameWorkspace: animateIfSameWorkspace,
                forceLayoutIfAlreadyFocused: forceLayoutIfAlreadyFocused,
                reason: reason,
                snapshot: result.disposition == .completed ? result.value : nil,
                freshFocus: result.disposition == .completed && result.value != nil,
                discoveryApp: canDiscover ? frontmost : nil
            )
            completion(adopted)
        }
    }

    func suspendWorkspaceFullscreenForExternalFocus(applyLayout: Bool) {
        // Per-window presentation follows tiled focus, even while another window has OS focus.
        guard layoutFullscreenMode == .perWorkspace else { return }
        if windowManagement.suspendWorkspaceFullscreen(), applyLayout {
            projectLayout(focusActiveWindow: false)
        }
    }

    @discardableResult
    func adoptFocusedElement(
        _ focusedElement: AXUIElement,
        pid: pid_t,
        applyLayout: Bool = true,
        animateIfSameWorkspace: Bool = false,
        forceLayoutIfAlreadyFocused: Bool = false,
        reason: String = "focus-adoption",
        snapshot: AXWindowReadSnapshot? = nil,
        freshFocus: Bool = true,
        discoveryApp: NSRunningApplication? = nil
    ) -> Bool {
        // During a quit macOS can report a replacement between successive
        // destroy notifications. Resolve the original strip first.
        if let current = activeWindow(), windowManagement.observation.destructionPending(current.element, pid: current.pid) {
            return false
        }
        guard snapshot?.minimized != true else { return false }
        lastKnownFocusedElements[pid] = focusedElement
        if mouseInteractionController.isActive {
            deferAXReconciliation(pid: pid, adoptFocused: true, reason: "mouse-focus-deferred")
            return false
        }
        guard !activeEmptyWorkspaceHasFocusAuthority else {
            debugLog("focus adoption suppressed reason=explicit-empty-workspace pid=\(pid) workspace=\(windowManagement.activeWorkspace + 1)")
            return false
        }
        if fullscreenSpaceChangeGuardIsActive() {
            suspendWorkspaceFullscreenForExternalFocus(applyLayout: applyLayout)
            debugLog("suppressing focus adoption during fullscreen space guard")
            return false
        }
        if let fullscreenState = windowManagement.fullscreenOSWindowStates.values.first(where: {
            $0.pid == pid && sameWindow($0.element, focusedElement)
        }) {
            suspendWorkspaceFullscreenForExternalFocus(applyLayout: false)
            enforceRememberedFullscreenOSWorkspaceIfNeeded(fullscreenState)
            debugLog("suppressing focus adoption while focused on remembered fullscreen app='\(fullscreenState.appName)' bundle='\(fullscreenState.bundleID ?? "nil")'")
            return false
        }

        // Use the title from the same read that identified focus, before a
        // formerly tiled window can receive workspace fullscreen sizing.
        var classificationChanged = false
        var appeared = false
        let known = allWindows().first { sameWindow($0.element, focusedElement) }
        if known == nil || known?.pendingTemporaryRemoval == true {
            // Focus often beats AXWindows by an entire settle interval. The
            // focused read already carries a complete window snapshot. Admit
            // only that one window; it says nothing about missing siblings.
            guard freshFocus, let snapshot, let discoveryApp,
                  discoveryApp.processIdentifier == pid, snapshot.handle.pid == pid,
                  sameWindow(snapshot.handle.element, focusedElement),
                  let found = focusedAppearance(from: snapshot, app: discoveryApp) else { return false }
            appeared = upsertDiscoveredWindow(found)
            classificationChanged = appeared
            if appeared {
                windowManagement.observation.noteWindowStateChange(pid: pid)
                windowManagement.saveActiveContext(signature: currentLogicalSpaceSignature())
            }
        } else if let snapshot, snapshot.fullscreenOS != true, let known {
            classificationChanged = upsertDiscoveredWindow(ManagedWindow(
                element: focusedElement, pid: pid, windowID: snapshot.handle.windowID,
                bundleID: known.bundleID, appName: known.appName, title: snapshot.title
            ))
        }

        if windowManagement.floatingWindows.contains(where: { sameWindow($0.element, focusedElement) }) {
            if applyLayout, classificationChanged || windowManagement.activeFullscreenState == .off {
                projectLayout(focusActiveWindow: false)
            }
            return true
        }

        if let loc = location(of: focusedElement) {
            let workspace = windowManagement.workspaces[loc.workspace]
            let confirmedAppearance = freshFocus && (appeared || workspace.stripMemory.awaitingFocus(of: workspace.columns[loc.column].id))
            if !confirmedAppearance, let active = activeWindow(),
               !sameWindow(active.element, focusedElement)
            {
                let now = CFAbsoluteTimeGetCurrent()
                let isStaleAuthoredActivation = forceLayoutIfAlreadyFocused
                    && active.pid == pid
                    && now < authoredPhysicalFocusUntil
                    && authoredPhysicalFocusElement.map {
                        sameWindow($0, active.element)
                    } == true
                if isStaleAuthoredActivation {
                    let delay = max(authoredPhysicalFocusUntil - now, 0.05)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self,
                              self.sessionController.isLayoutTrackingAllowed,
                              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                        else { return }
                        self.requestFocusedWindowAdoption(
                            pid: pid,
                            animateIfSameWorkspace: true,
                            forceLayoutIfAlreadyFocused: true,
                            reason: "authored-activation-settle"
                        )
                    }
                    return false
                }
                if !forceLayoutIfAlreadyFocused && now < keyboardFocusAuthorityUntil {
                    return false
                }
            }
            let shouldAnimate = applyLayout && animateIfSameWorkspace && !confirmedAppearance
                && windowManagement.activeWorkspace == loc.workspace
            let previousState = shouldAnimate ? captureLayoutState() : nil
            let row = workspace.columns[loc.column].windows.firstIndex { sameWindow($0.element, focusedElement) } ?? 0
            let changedFocus = windowManagement.activeWorkspace != loc.workspace || workspace.activeColumn != loc.column || workspace.columns[loc.column].activeRow != row
            let viewport = currentViewport()
            let scrollOffset: CGFloat
            if changedFocus, workspace.stripMemory.hasPendingInsertion {
                // A concurrent activation may fall back to a cached sibling or
                // the sole known window. Neither can confirm this insertion.
                guard freshFocus else { return false }
                let before = placementSnapshot(in: workspace, viewport: viewport)
                scrollOffset = workspace.stripMemory.adopt(workspace.columns[loc.column].id, in: workspace,
                    strip: before, alignment: focusAlignment) { original, pin in
                    placementOffset(in: workspace, viewport: viewport, before: original, pin: pin, focus: loc.column)
                } ?? before.offset
            } else {
                scrollOffset = horizontalCameraOffset(for: workspace, viewport: viewport)
            }
            let previousFullscreen = windowManagement.fullscreenState(in: workspace)
            setActiveWorkspace(loc.workspace)
            windowManagement.setActiveColumn(loc.column, in: workspace)
            workspace.columns[loc.column].activeRow = row
            workspace.stripMemory.noteFocus(in: workspace)
            let resumedFullscreen = windowManagement.resumeWorkspaceFullscreen(in: workspace)
            let fullscreenChanged = resumedFullscreen || previousFullscreen != windowManagement.fullscreenState(in: workspace)
            if changedFocus || fullscreenChanged {
                cancelWorkspaceBoundaryHold()
                focusStateGeneration &+= 1
            }
            let shouldProject = changedFocus || fullscreenChanged || forceLayoutIfAlreadyFocused || classificationChanged
            if shouldProject {
                // Preserve an implicit camera just as keyboard focus does.
                windowManagement.setScrollOffset(scrollOffset, in: workspace)
                revealActiveColumnIfNeeded(in: workspace, viewport: viewport)
            }
            if applyLayout, shouldProject {
                debugLog(
                    "focus adopted reason=\(reason) animated=\(shouldAnimate) workspace=\(loc.workspace + 1) column=\(loc.column + 1)"
                )
                projectLayout(
                    focusActiveWindow: false,
                    animated: shouldAnimate,
                    from: previousState
                )
            }
            return true
        }

        if applyLayout, classificationChanged {
            projectLayout(focusActiveWindow: false)
        }
        return false
    }

    func flushDestroyedWindows(pid: pid_t) {
        let batch = windowManagement.observation.takeDestroyedWindows(pid: pid)
        let live = tiledWindows().filter { window in
            window.pid == pid && batch.contains { sameWindow($0, window.element) }
        }
        guard !live.isEmpty else { return }
        let focused = activeWindow()
        removeStripWindows(live, preferRightFocus: true)
        for window in live { windowManagement.forgetRemovedRow(window.element) }
        projectLayout(focusActiveWindow: live.contains { $0 === focused }, layoutLockDelay: 0.02)
        saveActiveLogicalSpaceContext()
    }

    func startObservingApp(pid: pid_t) {
        windowManagement.observation.observeApplication(pid: pid, log: debugLog)
    }

    func handleAXNotificationImplementation(_ name: String, element: AXUIElement) {
        guard appPhase == .running,
              sessionController.isLayoutTrackingAllowed else {
            return
        }
        var notificationPID: pid_t = 0
        AXUIElementGetPid(element, &notificationPID)
        let authoredResize = name == kAXWindowResizedNotification
            && tiledWindow(for: element).map {
                layoutController.shouldIgnoreAuthoredFrameNotification(for: $0)
            } == true
        let isLifecycleChange = name == kAXUIElementDestroyedNotification
            || name == kAXWindowMiniaturizedNotification
            || name == kAXWindowDeminiaturizedNotification
            || name == kAXApplicationHiddenNotification
            || name == kAXApplicationShownNotification
            || (name == kAXWindowResizedNotification
                && !authoredResize
                && !layoutController.isActive
                && !manualResizeController.notificationsSuppressed)
        if isLifecycleChange {
            windowManagement.observation.noteWindowStateChange(pid: notificationPID)
        }
        if name == kAXWindowMiniaturizedNotification, axReconciliationShouldDefer || windowManagement.observation.transientWindowActive {
            tiledWindow(for: element)?.pendingTemporaryRemoval = true
        } else if name == kAXApplicationHiddenNotification {
            for window in tiledWindows() where window.pid == notificationPID {
                window.pendingTemporaryRemoval = true
            }
        }
        if name == kAXUIElementDestroyedNotification {
            temporaryPlacements.forget(element)
            windowManagement.forgetRemovedRow(element)
            windowManagement.forgetManualBehavior(for: element)
            windowManagement.forgetWindowFullscreen(for: element)
        }
        if debugLogging {
            debugLog("ax notification name=\(name) pid=\(notificationPID)")
        }
        if let interaction = mouseInteractionController.session,
           name == kAXUIElementDestroyedNotification || name == kAXWindowMiniaturizedNotification
                || name == kAXApplicationHiddenNotification {
            if sameWindow(interaction.window.element, element)
                || (name == kAXApplicationHiddenNotification && interaction.window.pid == notificationPID) {
                cancelMouseInteraction()
            }
        }
        if windowManagement.observation.transientWindowActive {
            cancelMouseInteraction()
            return
        }

        switch name {
        case kAXFocusedWindowChangedNotification,
             kAXMainWindowChangedNotification:
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let isFrontmost = frontmostPID == pid
            let unknown = !isKnownWindow(element)
            if unknown {
                // Keep an enumeration fallback for incomplete focused reads.
                scheduleAXCreationReconciliation(
                    pid: pid,
                    adoptFocused: isFrontmost,
                    reason: name
                )
            }
            guard isFrontmost else {
                let frontmostDescription = frontmostPID.map(String.init) ?? "nil"
                debugLog(
                    "ax focus adoption ignored reason=non-frontmost notification=\(name) pid=\(pid) frontmostPID=\(frontmostDescription)"
                )
                return
            }
            guard !axReconciliationShouldDefer,
                  unknown || CFAbsoluteTimeGetCurrent() >= suppressFocusedWindowNotificationsUntil
            else {
                deferAXReconciliation(pid: pid, adoptFocused: true, reason: name)
                return
            }
            requestFocusedWindowAdoption(
                pid: pid,
                animateIfSameWorkspace: true,
                reason: name
            )
        case kAXUIElementDestroyedNotification:
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            guard !axReconciliationShouldDefer else {
                guard isKnownWindow(element) else {
                    debugLog("ax notification ignored during snapshot reason=\(name) pid=\(pid) known=false")
                    return
                }
                deferAXReconciliation(pid: pid, adoptFocused: true, needsFullRescan: true, reason: name)
                return
            }
            if let window = tiledWindow(for: element), usesIntelligentPlacement(for: window),
               tiledWindows().contains(where: { $0.pid == window.pid && $0 !== window }) {
                windowManagement.observation.queueDestruction(element, pid: window.pid)
                return
            }
            if removeDestroyedWindowImmediately(element) {
                saveActiveLogicalSpaceContext()
            } else {
                windowManagement.observation.scheduleReconciliation(
                    .application(pid: pid, adoptFocused: true, source: .delayedProbe, reason: "destroyed-settle"),
                    delay: 0.08
                )
            }
        case kAXCreatedNotification,
             kAXWindowMiniaturizedNotification,
             kAXWindowDeminiaturizedNotification,
             kAXApplicationHiddenNotification,
             kAXApplicationShownNotification:
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            if name == kAXCreatedNotification {
                handleAXCreatedNotification(element, pid: pid, reason: name)
                return
            }
            if name == kAXWindowMiniaturizedNotification {
                guard !axReconciliationShouldDefer else {
                    deferAXReconciliation(pid: pid, adoptFocused: true, reason: name)
                    return
                }
                if removeMiniaturizedWindowImmediately(element, pid: pid, reason: name) {
                    return
                }
                windowManagement.observation.scheduleReconciliation(
                    .application(pid: pid, adoptFocused: true, source: .delayedProbe, reason: "miniaturized-settle"),
                    delay: 0.08
                )
                return
            }
            if name == kAXWindowDeminiaturizedNotification || name == kAXApplicationShownNotification,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                // Read-only, even during a layout lock. Adoption still waits for
                // admission and an authoritative frontmost focused identity.
                requestFocusedWindowAdoption(pid: pid, restoreFocusProbe: true, reason: name)
            }
            guard !axReconciliationShouldDefer else {
                deferAXReconciliation(pid: pid, adoptFocused: true, reason: name)
                return
            }
            windowManagement.observation.scheduleReconciliation(
                .application(pid: pid, adoptFocused: true, source: .delayedProbe, reason: "ax-state-settle"),
                delay: 0.08
            )
        case kAXWindowResizedNotification, kAXWindowMovedNotification:
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            if let interaction = mouseInteractionController.session,
               sameWindow(interaction.window.element, element) {
                if !interaction.ending {
                    observeMouseWindowFrame()
                    refreshMouseInteraction()
                }
                return
            }
            guard !axReconciliationShouldDefer else {
                guard tiledWindow(for: element) != nil else {
                    debugLog("ax notification ignored during snapshot reason=\(name) pid=\(pid) tracked=false")
                    return
                }
                deferAXReconciliation(pid: pid, adoptFocused: false, reason: name)
                return
            }
            // Reuse model identity when available. Never invoke private AX
            // window-ID mapping from the main-run-loop notification callback.
            let knownWindowID = self.allWindows().first {
                self.sameWindow($0.element, element)
            }?.windowID
            let handle = AXElementHandle(
                element: element,
                pid: pid,
                windowID: knownWindowID
            )
            let sessionGeneration = sessionController.resumeGeneration
            let interactionGeneration = mouseInteractionController.generation
            axOperations.readWindow(handle: handle) { [weak self] result in
                guard let self,
                      self.appPhase == .running,
                      self.sessionController.isLayoutTrackingAllowed,
                      self.sessionController.resumeGeneration == sessionGeneration,
                      self.mouseInteractionController.generation == interactionGeneration,
                      result.disposition == .completed,
                      let snapshot = result.value
                else { return }
                self.handleWindowFrameNotification(name, snapshot: snapshot)
            }
        default:
            break
        }
    }

    func handleWindowFrameNotification(
        _ name: String,
        snapshot: AXWindowReadSnapshot
    ) {
        let element = snapshot.handle.element
        noteFullscreenSpaceHelperIfNeeded(snapshot)
        if handleFullscreenOSTransitionIfNeeded(
            element,
            fullscreenOS: snapshot.fullscreenOS == true
        ) {
            return
        }
        guard let window = tiledWindow(for: element) else {
            layoutController.restoreFloatingVisibility()
            return
        }
        if mouseInteractionController.isActive { return }
        if layoutController.shouldIgnoreAuthoredFrameNotification(for: window) {
            if let frame = snapshot.frame {
                layoutController.recordPresentationFrame(frame, for: window)
            }
            return
        }
        guard !manualResizeController.notificationsSuppressed else { return }

        if let location = tiledWindowLocation(for: element),
           windowManagement.fullscreenState(in: location.workspace) != .off {
            guard !layoutController.isActive else { return }
            projectLayout(focusActiveWindow: false)
            return
        }
        if manualResizeController.isTracking {
            guard isManualResizeElement(element) else { return }
            beginOrContinueManualResize(for: element, observedFrame: snapshot.frame)
            return
        }
        guard !layoutController.isActive else { return }

        if name == kAXWindowResizedNotification
            || frameWidthDiffersFromLayout(for: element, observedFrame: snapshot.frame)
        {
            beginOrContinueManualResize(for: element, observedFrame: snapshot.frame)
            return
        }
        if let frame = snapshot.frame {
            layoutController.recordPresentationFrame(frame, for: window)
        }
        projectLayout(focusActiveWindow: false)
    }
}
