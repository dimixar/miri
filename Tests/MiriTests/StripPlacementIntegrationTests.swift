import AppKit
import ApplicationServices
import Darwin
import XCTest
@testable import miri

@MainActor
final class StripPlacementIntegrationTests: XCTestCase {
    private var nextElement: Int32 = 49000

    private func window(_ app: String, width: CGFloat = 1 / 3) -> ManagedWindow {
        nextElement += 1
        let window = ManagedWindow(element: AXUIElementCreateApplication(nextElement),
            pid: 50000 + Int32(app.utf8.first!), windowID: nil, bundleID: "test.\(app)", appName: app, title: "Untitled")
        window.manualWidthRatio = width
        return window
    }

    private func fixture(_ apps: String, active: Int, left: Int = 1, width: CGFloat = 1 / 3,
                         alignment: FocusAlignment = .default, rules: [WindowRule] = [],
                         rows: Int = 1) throws -> (Miri, Workspace) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("miri-placement-\(UUID()).json")
        var config = MiriConfig.fallback
        config.focusAlignment = alignment
        config.rowsPerColumn = rows
        config.persistLayout = false
        config.restoreOnExit = false
        config.rules = rules
        try JSONEncoder().encode(config).write(to: url)
        let previous = ProcessInfo.processInfo.environment["MIRI_CONFIG"]
        setenv("MIRI_CONFIG", url.path, 1)
        defer {
            if let previous { setenv("MIRI_CONFIG", previous, 1) } else { unsetenv("MIRI_CONFIG") }
            try? FileManager.default.removeItem(at: url)
        }
        let miri = Miri()
        miri.sessionController.pauseForUnavailableSession()
        let workspace = try XCTUnwrap(miri.activeWorkspaceObject())
        workspace.columns = apps.map { Column(windows: [window(String($0), width: width)]) }
        workspace.activeColumn = active
        workspace.scrollOffset = CGFloat(left) * width * miri.currentViewport().width
        return (miri, workspace)
    }

    private func shown(_ miri: Miri, _ workspace: Workspace) -> String {
        let strip = miri.stripSnapshot(in: workspace, viewport: miri.currentViewport(), recent: [])
        return strip.visible.map { workspace.columns[$0].activeWindow!.appName }.joined()
    }

    private func discoverAndFocus(_ window: ManagedWindow, in miri: Miri) {
        let prior = miri.activeWindow()
        XCTAssertTrue(miri.upsertDiscoveredWindow(window))
        XCTAssertTrue(miri.activeWindow() === prior, "Discovery must not confer focus")
        XCTAssertTrue(miri.adoptFocusedElement(window.element, pid: window.pid, applyLayout: false))
        XCTAssertTrue(miri.activeWindow() === window)
    }

    func testNestedDiscoveriesAndReverseClosesRestoreExactCameraAndFocus() throws {
        for mode: FocusAlignment in [.default, .centeredSmart] {
            let (miri, workspace) = try fixture("DABCE", active: 2, alignment: mode)
            let before = workspace.windows
            let offset = try XCTUnwrap(workspace.scrollOffset)
            let x = window("X"), y = window("Y")
            discoverAndFocus(x, in: miri)
            XCTAssertEqual(shown(miri, workspace), "AXB")
            discoverAndFocus(y, in: miri)
            XCTAssertEqual(shown(miri, workspace), "AYX")
            XCTAssertTrue(miri.removeDestroyedWindowImmediately(y.element))
            XCTAssertTrue(workspace.activeWindow === x)
            XCTAssertEqual(shown(miri, workspace), "AXB")
            XCTAssertTrue(miri.removeDestroyedWindowImmediately(x.element))
            XCTAssertTrue(workspace.activeWindow === before[2])
            XCTAssertEqual(workspace.windows.map(\.element), before.map(\.element))
            XCTAssertEqual(try XCTUnwrap(workspace.scrollOffset), offset, accuracy: 0.001)
            XCTAssertEqual(shown(miri, workspace), "ABC")
        }
    }

    func testVisibleSiblingAnchorDoesNotReplacePriorFocusOnClose() throws {
        let (miri, workspace) = try fixture("DABCE", active: 2)
        let prior = workspace.activeWindow
        let incoming = window("A")
        discoverAndFocus(incoming, in: miri)
        XCTAssertEqual(workspace.activeColumn, 2)
        XCTAssertEqual(shown(miri, workspace), "ABC")
        miri.removeWindow(incoming)
        XCTAssertTrue(workspace.activeWindow === prior)
        XCTAssertEqual(shown(miri, workspace), "ABC")
    }

    func testClosingAnEdgeInsertionRestoresFocusWithoutReplayingTheOldCamera() throws {
        for mode: FocusAlignment in [.default, .centeredSmart] {
            for (apps, focus, count, opened, closed) in [
                ("DAABE", 1, 3, "XAA", "DAA"), ("DABBE", 3, 3, "BBX", "BBE"),
                ("DAAE", 1, 2, "XA", "DA"), ("DAAE", 2, 2, "AX", "AE")
            ] {
                let width = 1 / CGFloat(count)
                let (miri, workspace) = try fixture(apps, active: focus, width: width, alignment: mode)
                let prior = workspace.activeWindow
                let x = window("X", width: width)
                discoverAndFocus(x, in: miri)
                XCTAssertEqual(shown(miri, workspace), opened)
                let viewport = miri.currentViewport()
                let before = miri.placementSnapshot(in: workspace, viewport: viewport)
                XCTAssertTrue(miri.removeDestroyedWindowImmediately(x.element))
                XCTAssertTrue(workspace.activeWindow === prior)
                XCTAssertEqual(shown(miri, workspace), closed)
                let after = miri.placementSnapshot(in: workspace, viewport: viewport)
                for index in before.visible where index != before.active {
                    let survivor = try XCTUnwrap(after.tiles.first { $0.id == before.tiles[index].id })
                    XCTAssertEqual(survivor.x, before.tiles[index].x, accuracy: 0.001)
                }
            }
        }
    }

    func testOversizedOutsideTileDoesNotRecenterWideSurvivor() throws {
        let (miri, workspace) = try fixture("DAB", active: 1, left: 0, alignment: .centeredSmart)
        for (column, width) in zip(workspace.columns, [CGFloat(0.7), 0.4, 0.6]) {
            column.widthRatio = width
        }
        let viewport = miri.currentViewport()
        workspace.scrollOffset = 0.7 * viewport.width
        XCTAssertEqual(shown(miri, workspace), "AB")
        miri.removeWindow(workspace.windows[1])
        XCTAssertEqual(shown(miri, workspace), "B")
        XCTAssertEqual(workspace.activeWindow?.appName, "B")
        let after = miri.placementSnapshot(in: workspace, viewport: viewport)
        XCTAssertEqual(after.tiles[after.active].x, 0.4 * viewport.width, accuracy: 0.001)
    }

    func testCenterHistoryStillResolvesWhichSideFillsTheGap() throws {
        let (miri, workspace) = try fixture("DAABE", active: 2)
        let prior = workspace.activeWindow
        let x = window("X")
        discoverAndFocus(x, in: miri)
        XCTAssertEqual(shown(miri, workspace), "AXB")
        miri.removeWindow(x)
        XCTAssertTrue(workspace.activeWindow === prior)
        XCTAssertEqual(shown(miri, workspace), "AAB")
    }

    func testExistingEdgeRemovalRefillsFromOutsideForCloseMinimizeHideAndQuit() throws {
        for (apps, focus, count, expected) in [("ABBCD", 3, 3, "BBD"), ("DBAA", 1, 2, "DA")] {
            for operation in ["close", "minimize", "hide", "quit"] {
                let (miri, workspace) = try fixture(apps, active: focus, width: 1 / CGFloat(count))
                let removed = try XCTUnwrap(workspace.activeWindow)
                switch operation {
                case "close": XCTAssertTrue(miri.removeDestroyedWindowImmediately(removed.element))
                case "minimize":
                    XCTAssertTrue(miri.removeMiniaturizedWindowImmediately(removed.element, pid: removed.pid, reason: "test"))
                case "hide":
                    removed.isMinimized = true
                    XCTAssertTrue(miri.reconcileDiscoveredWindows([], replacingPID: removed.pid, layoutLockDelay: 0, applyLayout: false))
                default: miri.removeWindows(forPID: removed.pid, applyLayout: false)
                }
                XCTAssertEqual(shown(miri, workspace), expected, operation)
                XCTAssertEqual(workspace.activeWindow?.appName, "D", operation)
            }
        }
    }

    func testManualFocusChangeWinsOverInverse() throws {
        let (miri, workspace) = try fixture("DABCE", active: 2)
        let incoming = window("A")
        discoverAndFocus(incoming, in: miri)
        miri.focusColumn(by: 2, in: workspace, viewport: miri.currentViewport())
        let current = workspace.activeWindow
        miri.removeWindow(incoming)
        XCTAssertTrue(workspace.activeWindow === current)
        XCTAssertEqual(shown(miri, workspace), "ABC")
    }

    func testQuitIsOneCompactionAndDoesNotResetUnrelatedWorkspace() throws {
        for (apps, focus, left, expected) in [("DEAABC", 3, 2, "DEB"), ("CABAD", 2, 1, "CBD"), ("CBAADE", 2, 1, "BDE")] {
            let (miri, workspace) = try fixture(apps, active: focus, left: left)
            miri.ensureWorkspaceExists(1)
            let other = miri.windowManagement.workspaces[1]
            other.columns = [Column(windows: [window("Z")])]
            other.scrollOffset = 19
            let departing = try XCTUnwrap(workspace.windows.first { $0.appName == "A" })
            miri.removeWindows(forPID: departing.pid, applyLayout: false)
            XCTAssertEqual(shown(miri, workspace), expected)
            XCTAssertEqual(other.scrollOffset, 19)
            XCTAssertEqual(workspace.activeWindow?.appName, String(expected[expected.index(after: expected.startIndex)]))
        }
    }

    func testQuitWithNoVisibleSurvivorUsesMostRecentRemainingFocus() throws {
        let (miri, workspace) = try fixture("DEAAABC", active: 5, left: 3)
        let previous = workspace.activeWindow
        miri.focusColumn(by: -2, in: workspace, viewport: miri.currentViewport())
        workspace.scrollOffset = 2 * miri.currentViewport().width / 3
        XCTAssertEqual(shown(miri, workspace), "AAA")
        miri.removeWindows(forPID: try XCTUnwrap(workspace.activeWindow).pid, applyLayout: false)
        XCTAssertTrue(workspace.activeWindow === previous)
        XCTAssertEqual(shown(miri, workspace), "EBC")
    }

    func testReturnWithSameAnchorRetainsIdentityAndWidth() throws {
        let (miri, workspace) = try fixture("DABCE", active: 2)
        let prior = workspace.activeWindow
        let incoming = window("A")
        discoverAndFocus(incoming, in: miri)
        let order = workspace.columns.map(\.id)
        XCTAssertTrue(miri.removeMiniaturizedWindowImmediately(incoming.element, pid: incoming.pid, reason: "test"))
        XCTAssertTrue(workspace.activeWindow === prior)
        let revived = ManagedWindow(element: incoming.element, pid: incoming.pid, windowID: nil,
                                    bundleID: incoming.bundleID, appName: "A", title: "Changed title")
        XCTAssertTrue(miri.upsertDiscoveredWindow(revived))
        XCTAssertTrue(workspace.activeWindow === prior)
        XCTAssertEqual(workspace.columns.map(\.id), order)
        XCTAssertEqual(revived.manualWidthRatio, incoming.manualWidthRatio)
        XCTAssertTrue(miri.temporaryPlacements.isEmpty)
    }

    func testFirefoxReturnsBesideTelegramInsteadOfAtOldStripEnd() throws {
        for mode: FocusAlignment in [.default, .centeredSmart] {
            for minimize in [true, false] {
                let (miri, workspace) = try fixture("FABCT", active: 0, left: 0, width: 0.5, alignment: mode)
                let firefox = workspace.windows[0], telegram = workspace.windows[4]
                let others = Array(workspace.windows.dropFirst())
                if minimize {
                    XCTAssertTrue(miri.removeMiniaturizedWindowImmediately(firefox.element, pid: firefox.pid, reason: "test"))
                } else {
                    firefox.isMinimized = true
                    XCTAssertTrue(miri.reconcileDiscoveredWindows([], replacingPID: firefox.pid, layoutLockDelay: 0, applyLayout: false))
                }
                XCTAssertTrue(miri.adoptFocusedElement(telegram.element, pid: telegram.pid, applyLayout: false))
                XCTAssertEqual(shown(miri, workspace), "CT")
                // The first activation can precede discovery. It must not move
                // focus to Telegram's neighbor or lose the placement anchor.
                XCTAssertFalse(miri.adoptFocusedElement(firefox.element, pid: firefox.pid, applyLayout: false))
                let returning = ManagedWindow(element: firefox.element, pid: firefox.pid, windowID: nil,
                    bundleID: firefox.bundleID, appName: "F", title: "New tab")
                XCTAssertTrue(miri.reconcileDiscoveredWindows([returning], replacingPID: firefox.pid, layoutLockDelay: 0, applyLayout: false))
                XCTAssertTrue(workspace.activeWindow === telegram)
                XCTAssertEqual(workspace.windows.map(\.appName).joined(), "ABCFT")
                XCTAssertEqual(returning.manualWidthRatio, 0.5)
                XCTAssertFalse(miri.adoptFocusedElement(returning.element, pid: returning.pid,
                                                        applyLayout: false, freshFocus: false))
                XCTAssertTrue(workspace.activeWindow === telegram)
                XCTAssertTrue(miri.adoptFocusedElement(returning.element, pid: returning.pid, applyLayout: false))
                XCTAssertTrue(workspace.activeWindow === returning)
                XCTAssertEqual(shown(miri, workspace), "CF")
                XCTAssertEqual(workspace.windows.filter { $0 !== returning }.map(\.element), others.map(\.element))
                XCTAssertFalse(miri.upsertDiscoveredWindow(returning))
                XCTAssertEqual(workspace.columns.count, 5)
            }
        }
    }

    func testLiveScanCannotReplayStartupFocusWhileAnotherAppIsReturning() throws {
        let (miri, workspace) = try fixture("XRRB", active: 3, left: 2, width: 0.5, alignment: .centeredSmart)
        let returning = workspace.windows[0], saved = workspace.windows[1], anchor = workspace.windows[3]
        miri.windowManagement.setWidthRatio(1, for: returning)
        workspace.scrollOffset = 1.5 * miri.currentViewport().width
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("miri-focus-\(UUID()).json")
        let snapshot = PersistentLayoutSnapshot(version: 2, activeWorkspace: 0, activeColumns: [0],
            focusedWindow: miri.persistentIdentity(for: saved), windows: [])
        try JSONEncoder().encode(snapshot).write(to: url)
        defer {
            miri.persistenceController.stopTimers()
            try? FileManager.default.removeItem(at: url)
        }
        var config = MiriConfig.fallback
        config.persistLayout = true
        config.restoreOnExit = false
        config.statePath = url.path
        miri.persistenceController.reconfigure(PersistenceConfiguration(config: config))
        XCTAssertTrue(miri.removeMiniaturizedWindowImmediately(returning.element, pid: returning.pid, reason: "test"))
        XCTAssertTrue(miri.temporaryPlacements.hasReturn(forPID: returning.pid, contextID: 0))
        XCTAssertFalse(miri.temporaryPlacements.hasReturn(forPID: saved.pid, contextID: 0))
        // No AX result yet: the returning identity isn't in the scan, so
        // checking for a discovered return alone would not protect this case.
        for source: ReconciliationIntent.Source in [.accessibility, .periodicTimer, .workspace, .delayedProbe, .sessionRecovery] {
            XCTAssertFalse(miri.restorePersistentFocusedWindow(for: source))
            XCTAssertTrue(workspace.activeWindow === anchor)
        }
        discoverAndFocus(returning, in: miri)
        XCTAssertEqual(workspace.windows.map(\.appName).joined(), "RRXB")
        XCTAssertEqual(shown(miri, workspace), "X")
        XCTAssertFalse(miri.temporaryPlacements.hasReturn(forPID: returning.pid, contextID: 0))
        XCTAssertTrue(miri.restorePersistentFocusedWindow(for: .startup))
        XCTAssertTrue(workspace.activeWindow === saved)
    }

    func testFocusedReadPlacesNewAndReturningTilesBeforeEnumeration() throws {
        let app = NSRunningApplication.current
        for returning in [false, true] {
            let (miri, workspace) = try fixture("ABCT", active: 3, left: 2, width: 0.5, alignment: .centeredSmart)
            let telegram = workspace.windows[3]
            miri.windowManagement.setWidthRatio(0.33, for: telegram)
            let element = AXUIElementCreateApplication(49099)
            let pid = app.processIdentifier
            if returning {
                let old = ManagedWindow(element: element, pid: pid, windowID: 987,
                    bundleID: app.bundleIdentifier, appName: "F", title: "First title")
                old.manualWidthRatio = 0.5
                workspace.columns.insert(Column(windows: [old]), at: 0)
                workspace.activeColumn += 1
                workspace.scrollOffset = 3 * miri.currentViewport().width / 2
                XCTAssertTrue(miri.removeMiniaturizedWindowImmediately(element, pid: pid, reason: "test"))
            }
            miri.keyboardFocusAuthorityUntil = CFAbsoluteTimeGetCurrent() + 1.5
            let snapshot = AXWindowReadSnapshot(handle: AXElementHandle(element: element, pid: pid, windowID: nil),
                role: kAXWindowRole, subrole: kAXStandardWindowSubrole, title: "New title", minimized: false,
                fullscreenOS: false, frame: miri.currentViewport(), positionSettable: true, sizeSettable: true)
            XCTAssertFalse(miri.adoptFocusedElement(element, pid: pid, applyLayout: false, snapshot: snapshot,
                                                    freshFocus: false, discoveryApp: app))
            XCTAssertTrue(workspace.activeWindow === telegram)
            XCTAssertTrue(miri.adoptFocusedElement(element, pid: pid, applyLayout: false, snapshot: snapshot, discoveryApp: app))
            XCTAssertEqual(workspace.activeWindow?.element, element)
            XCTAssertEqual(workspace.activeColumn, 3)
            XCTAssertTrue(workspace.windows.last === telegram)
            if returning { XCTAssertEqual(workspace.activeWindow?.windowID, 987) }
            let placement = workspace.columns.map(\.id)
            let offset = workspace.scrollOffset
            let later = ManagedWindow(element: element, pid: pid, windowID: 987,
                bundleID: app.bundleIdentifier, appName: app.localizedName ?? "Test", title: "New title")
            _ = miri.reconcileDiscoveredWindows([later], replacingPID: pid, layoutLockDelay: 0, applyLayout: false)
            XCTAssertEqual(workspace.columns.map(\.id), placement)
            XCTAssertEqual(workspace.scrollOffset, offset)
            XCTAssertEqual(workspace.activeWindow?.element, element)
        }
    }

    func testDeferredMinimizeThenRestoreWithoutAnInterveningEmptyScan() throws {
        let (miri, workspace) = try fixture("FABCT", active: 4, left: 3, width: 0.5, alignment: .centeredSmart)
        let old = workspace.windows[0], telegram = workspace.windows[4]
        old.pendingTemporaryRemoval = true
        let found = ManagedWindow(element: old.element, pid: old.pid, windowID: nil,
                                  bundleID: old.bundleID, appName: "F", title: "Reopened")
        XCTAssertTrue(miri.reconcileDiscoveredWindows([found], replacingPID: old.pid, layoutLockDelay: 0, applyLayout: false))
        XCTAssertTrue(workspace.activeWindow === telegram)
        XCTAssertEqual(workspace.windows.map(\.appName).joined(), "ABCFT")
        miri.keyboardFocusAuthorityUntil = CFAbsoluteTimeGetCurrent() + 1.5
        XCTAssertFalse(miri.adoptFocusedElement(workspace.windows[2].element, pid: workspace.windows[2].pid, applyLayout: false))
        XCTAssertTrue(miri.adoptFocusedElement(found.element, pid: found.pid, applyLayout: false))
        XCTAssertTrue(workspace.activeWindow === found)
        XCTAssertEqual(shown(miri, workspace), "CF")
    }

    func testLateFullScanDiscardsOnlyResultsThatPredateAnAppearanceOrMinimize() throws {
        let (miri, workspace) = try fixture("FABCT", active: 4, left: 3, width: 0.5)
        let firefox = workspace.windows[0], telegram = workspace.windows[4]
        let barrier = FullWindowDiscoveryAccumulator(generation: 1, pids: [firefox.pid, telegram.pid], completion: { _ in })
        let observation = miri.windowManagement.observation
        let generations = [firefox.pid: observation.stateGeneration(for: firefox.pid),
                           telegram.pid: observation.stateGeneration(for: telegram.pid)]
        barrier.observations.append(miri.observationDescriptor(for: firefox))
        XCTAssertFalse(barrier.recordCompletion(pid: firefox.pid))
        observation.noteWindowStateChange(pid: firefox.pid)
        barrier.observations.append(miri.observationDescriptor(for: telegram))
        XCTAssertTrue(barrier.recordCompletion(pid: telegram.pid))
        barrier.discardStaleResults(since: generations, using: observation)
        XCTAssertEqual(barrier.observations.map(\.pid), [telegram.pid])
        XCTAssertEqual(barrier.unavailablePIDs, [firefox.pid])
        XCTAssertEqual(barrier.stalePIDs, [firefox.pid])
    }

    func testHiddenStackReappearsOnceOnCurrentWorkspace() throws {
        let (miri, workspace) = try fixture("ABT", active: 2, left: 1, width: 0.5, rows: 2)
        miri.ensureWorkspaceExists(1)
        let other = miri.windowManagement.workspaces[1]
        let first = window("F", width: 0.5), second = window("F", width: 0.5)
        other.columns = [Column(windows: [first, second], heightRatios: [0.25, 0.75]), Column(windows: [window("X")])]
        for row in [first, second] { row.isMinimized = true }
        XCTAssertTrue(miri.reconcileDiscoveredWindows([], replacingPID: first.pid, layoutLockDelay: 0, applyLayout: false))
        for row in [second, first] { row.isMinimized = false }
        XCTAssertTrue(miri.reconcileDiscoveredWindows([second, first], replacingPID: first.pid, layoutLockDelay: 0, applyLayout: false))
        XCTAssertTrue(miri.activeWorkspaceObject() === workspace)
        XCTAssertEqual(workspace.activeWindow?.appName, "T")
        XCTAssertEqual(other.windows.map(\.appName), ["X"])
        XCTAssertEqual(workspace.columns[2].windows.map(\.element), [first.element, second.element])
        XCTAssertEqual(workspace.columns[2].heightRatios, [0.25, 0.75])
        XCTAssertTrue(miri.adoptFocusedElement(first.element, pid: first.pid, applyLayout: false))
        XCTAssertTrue(workspace.activeWindow === first)
        XCTAssertEqual(shown(miri, workspace), "BF")
    }

    func testUnhideUsesVisibleSiblingRatherThanOriginalColumn() throws {
        let (miri, workspace) = try fixture("FABFT", active: 4, left: 3, width: 0.5)
        let returning = workspace.windows[0], sibling = workspace.windows[3], telegram = workspace.windows[4]
        returning.isMinimized = true
        XCTAssertTrue(miri.reconcileDiscoveredWindows([sibling], replacingPID: returning.pid, layoutLockDelay: 0, applyLayout: false))
        returning.isMinimized = false
        discoverAndFocus(returning, in: miri)
        XCTAssertTrue(workspace.windows[2] === sibling)
        XCTAssertTrue(workspace.windows[3] === returning)
        XCTAssertTrue(workspace.windows[4] === telegram)
        XCTAssertEqual(shown(miri, workspace), "FT")
    }

    func testHiddenAppReappearsByCurrentFocusAndAdoptsTheSelectedIdentity() throws {
        let (miri, workspace) = try fixture("CABAD", active: 2)
        let original = workspace.windows
        let hidden = original.filter { $0.appName == "A" }
        for item in hidden { item.isMinimized = true }
        XCTAssertTrue(miri.reconcileDiscoveredWindows([], replacingPID: hidden[0].pid, layoutLockDelay: 0, applyLayout: false))
        XCTAssertEqual(shown(miri, workspace), "CBD")
        let restored = hidden.reversed().map { old in
            ManagedWindow(element: old.element, pid: old.pid, windowID: nil, bundleID: old.bundleID, appName: "A", title: "Renamed")
        }
        XCTAssertTrue(miri.reconcileDiscoveredWindows(restored, replacingPID: hidden[0].pid, layoutLockDelay: 0, applyLayout: false))
        XCTAssertEqual(workspace.windows.map(\.appName).joined(), "CAABD")
        XCTAssertTrue(workspace.activeWindow === original[2])
        XCTAssertTrue(miri.adoptFocusedElement(restored[0].element, pid: restored[0].pid, applyLayout: false))
        XCTAssertTrue(workspace.activeWindow === restored[0])
        XCTAssertEqual(shown(miri, workspace), "CAA")
    }

    func testSmartCenterGivesWayToFittingPairAndReturnsAfterRemoval() throws {
        let (miri, workspace) = try fixture("A", active: 0, left: 0, width: 0.5, alignment: .centeredSmart)
        let incoming = window("B", width: 0.5)
        discoverAndFocus(incoming, in: miri)
        XCTAssertEqual(shown(miri, workspace), "BA")
        miri.removeWindow(incoming)
        XCTAssertEqual(try XCTUnwrap(workspace.scrollOffset), -miri.currentViewport().width / 4, accuracy: 0.001)
    }

    func testDestroyBurstFlushesOnNextMainQueueTurnWithoutATimer() async {
        var deliveries: [pid_t] = []
        let observation = WindowObservationController(axOperations: AXOperationController(log: { _ in })) { event in
            if case .windows(.destructionBatchDue(let pid)) = event { deliveries.append(pid) }
        }
        let sibling = window("A"), other = window("A")
        observation.queueDestruction(sibling.element, pid: sibling.pid)
        observation.queueDestruction(other.element, pid: other.pid)
        XCTAssertTrue(deliveries.isEmpty)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertEqual(deliveries, [sibling.pid])
        XCTAssertEqual(observation.takeDestroyedWindows(pid: sibling.pid), [sibling.element, other.element])
    }

    func testQueuedDestroyBurstSurvivesIntermediateFocusAndDuplicateEvents() throws {
        let (miri, workspace) = try fixture("DEAABC", active: 3, left: 2)
        let windows = workspace.windows
        let observation = miri.windowManagement.observation
        observation.queueDestruction(windows[3].element, pid: windows[3].pid)
        XCTAssertFalse(miri.adoptFocusedElement(windows[4].element, pid: windows[4].pid, applyLayout: false))
        observation.queueDestruction(windows[2].element, pid: windows[2].pid)
        observation.queueDestruction(windows[3].element, pid: windows[3].pid)
        miri.flushDestroyedWindows(pid: windows[3].pid)
        miri.flushDestroyedWindows(pid: windows[3].pid)
        XCTAssertEqual(shown(miri, workspace), "DEB")
        XCTAssertTrue(workspace.activeWindow === windows[1])
    }

    func testEarlierDiscoveryCanBeTheValidatedFocusInAMultiWindowScan() throws {
        let (miri, workspace) = try fixture("DABCE", active: 2)
        let prior = workspace.activeWindow
        let first = window("A"), second = window("C")
        XCTAssertTrue(miri.upsertDiscoveredWindow(first))
        XCTAssertTrue(miri.upsertDiscoveredWindow(second))
        XCTAssertTrue(miri.adoptFocusedElement(first.element, pid: first.pid, applyLayout: false))
        XCTAssertTrue(workspace.activeWindow === first)
        let strip = miri.placementSnapshot(in: workspace, viewport: miri.currentViewport())
        XCTAssertEqual(strip.tiles[strip.active].x, 0, accuracy: 0.001)
        miri.removeWindow(first)
        XCTAssertTrue(workspace.activeWindow === prior)
        XCTAssertTrue(workspace.windows.contains { $0 === second })
    }

    func testChangedGeometryDiscardsInverseAndPreservesNeighborPreference() throws {
        let (miri, workspace) = try fixture("DABCE", active: 2)
        let sibling = workspace.windows[1]
        let incoming = window("A")
        discoverAndFocus(incoming, in: miri)
        miri.windowManagement.setWidthRatio(0.25, for: workspace.windows.last!)
        miri.removeWindow(incoming)
        XCTAssertTrue(workspace.activeWindow === sibling)
        XCTAssertEqual(workspace.columns.last?.widthRatio, 0.25)
    }

    func testVisibleInactiveStackRowCanAnchorANewSibling() throws {
        let (miri, workspace) = try fixture("DABCE", active: 2)
        workspace.columns[1].append(window("X"))
        workspace.columns[1].activeRow = 0
        let incoming = window("X")
        discoverAndFocus(incoming, in: miri)
        let strip = miri.placementSnapshot(in: workspace, viewport: miri.currentViewport())
        XCTAssertEqual(strip.tiles[strip.active].x, 0, accuracy: 0.001)
        XCTAssertEqual(workspace.columns[1].windows.count, 2)
    }

    func testExplicitRuleAndRoutingWinWithoutActivatingDestination() throws {
        let (miri, workspace) = try fixture("DABCE", active: 2, rules: [
            WindowRule(appName: "X", openPosition: .end), WindowRule(appName: "Y", workspace: 2)
        ])
        let x = window("X"), y = window("Y")
        XCTAssertTrue(miri.upsertDiscoveredWindow(x))
        XCTAssertTrue(workspace.windows.last === x)
        XCTAssertTrue(miri.upsertDiscoveredWindow(y))
        XCTAssertTrue(miri.activeWorkspaceObject() === workspace)
        XCTAssertTrue(miri.windowManagement.workspaces[1].activeWindow === y)
    }
}
