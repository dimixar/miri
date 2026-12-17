import ApplicationServices
import Foundation
import XCTest
@testable import miri

@MainActor
final class TemporaryStripPlacementsTests: XCTestCase {
    private func management() -> WindowManagement {
        WindowManagement(axOperations: AXOperationController(log: { _ in }), emit: { _ in })
    }

    private func window(_ id: Int32, pid: pid_t = 4242, width: CGFloat = 0.4) -> ManagedWindow {
        let window = ManagedWindow(element: AXUIElementCreateApplication(id), pid: pid, windowID: nil,
                                   bundleID: "test.editor", appName: "Editor", title: "Untitled")
        window.manualWidthRatio = width
        return window
    }

    private func rediscovered(_ window: ManagedWindow) -> ManagedWindow {
        ManagedWindow(element: window.element, pid: window.pid, windowID: window.windowID,
                      bundleID: window.bundleID, appName: window.appName, title: "Renamed")
    }

    func testReverseUnhideRestoresColumnsByIdentityWithoutChangingSurvivingFocus() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let windows = (1...5).map { window(Int32($0), width: CGFloat($0) / 10) }
        workspace.columns = windows.map { Column(windows: [$0]) }
        let ids = workspace.columns.map(\.id)
        workspace.activeColumn = 2
        for index in [0, 1, 3, 4] {
            records.remember(windows[index], in: workspace, contextID: management.activeLogicalSpaceContextID)
        }
        for index in [0, 1, 3, 4] { management.remove(windows[index]) }
        for index in [4, 3, 1, 0] {
            let restored = rediscovered(windows[index])
            XCTAssertTrue(records.restore(restored, using: management, capacity: 1))
            XCTAssertEqual(restored.manualWidthRatio, CGFloat(index + 1) / 10)
            XCTAssertTrue(workspace.activeWindow === windows[2])
        }
        XCTAssertEqual(workspace.columns.map(\.id), ids)
        XCTAssertEqual(workspace.windows.map(\.element), windows.map(\.element))
    }

    func testAllHiddenRowsRestoreOriginalColumnAndSharesInReverseOrder() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let windows = (1...3).map { window(Int32($0)) }
        let column = Column(windows: windows, activeRow: 1, widthRatio: 0.6, heightRatios: [0.2, 0.3, 0.5])
        workspace.columns = [column]
        for window in windows { records.remember(window, in: workspace, contextID: 0) }
        for window in windows { management.remove(window) }
        XCTAssertTrue(workspace.isEmpty)
        for window in windows.reversed() {
            XCTAssertTrue(records.restore(rediscovered(window), using: management, capacity: 3))
        }
        XCTAssertEqual(workspace.columns.count, 1)
        XCTAssertEqual(workspace.columns[0].id, column.id)
        XCTAssertEqual(workspace.windows.map(\.element), windows.map(\.element))
        for (actual, expected) in zip(workspace.columns[0].heightRatios, [CGFloat(0.2), 0.3, 0.5]) {
            XCTAssertEqual(actual, expected, accuracy: 0.00001)
        }
        XCTAssertEqual(workspace.columns[0].widthRatio, 0.6)
        XCTAssertTrue(workspace.windows.allSatisfy { $0.manualWidthRatio == 0.6 })
    }

    func testSurvivingStackWidthAndFocusWinOverRememberedGeometry() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let first = window(1, width: 0.3), second = window(2, width: 0.7)
        let column = Column(windows: [first, second], widthRatio: 0.3, heightRatios: [0.25, 0.75])
        workspace.columns = [column]
        records.remember(second, in: workspace, contextID: 0)
        management.remove(second)
        management.setWidthRatio(0.8, for: first)
        let restored = rediscovered(second)
        XCTAssertTrue(records.restore(restored, using: management, capacity: 3))
        XCTAssertEqual(restored.manualWidthRatio, 0.3)
        XCTAssertEqual(column.widthRatio, 0.8)
        XCTAssertTrue(workspace.activeWindow === first)
        XCTAssertEqual(column.windows.map(\.element), [first.element, second.element])
    }

    func testReturningRowDoesNotUndoAManualResizeOfSurvivors() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let windows = (1...3).map { window(Int32($0)) }
        let column = Column(windows: windows, heightRatios: [0.2, 0.3, 0.5])
        workspace.columns = [column]
        records.remember(windows[0], in: workspace, contextID: 0)
        management.remove(windows[0])
        column.heightRatios = [0.75, 0.25]
        XCTAssertTrue(records.restore(rediscovered(windows[0]), using: management, capacity: 3))
        for (actual, expected) in zip(column.heightRatios, [CGFloat(0.2), 0.6, 0.2]) {
            XCTAssertEqual(actual, expected, accuracy: 0.00001)
        }
    }

    func testHideAndUnhideDoesNotActivateBackgroundWorkspace() throws {
        let management = management(), records = TemporaryStripPlacements()
        management.ensureWorkspaceExists(1)
        let workspace = management.workspaces[1]
        let hidden = window(1)
        workspace.columns = [Column(windows: [hidden])]
        records.remember(hidden, in: workspace, contextID: 0, workspaceIndex: 1)
        management.remove(hidden)
        XCTAssertTrue(records.restore(rediscovered(hidden), using: management, capacity: 1))
        XCTAssertEqual(management.activeWorkspace, 0)
        XCTAssertEqual(workspace.windows.map(\.element), [hidden.element])
    }

    func testTrimmedBackgroundWorkspaceIsRecreatedAtOriginalIndex() throws {
        let management = management(), records = TemporaryStripPlacements()
        management.ensureWorkspaceExists(2)
        let hidden = window(1)
        do {
            let workspace = management.workspaces[2]
            workspace.columns = [Column(windows: [hidden])]
            records.remember(hidden, in: workspace, contextID: 0, workspaceIndex: 2)
            management.remove(hidden)
        }
        management.reconcileWorkspaceCapacity(minimumCount: 1)
        XCTAssertEqual(management.workspaces.count, 1)
        XCTAssertTrue(records.restore(rediscovered(hidden), using: management, capacity: 1))
        XCTAssertEqual(management.workspaces.count, 3)
        XCTAssertEqual(management.workspaces[2].windows.map(\.element), [hidden.element])
        XCTAssertEqual(management.activeWorkspace, 0)
    }

    func testContextMismatchDoesNotConsumeReturnRecord() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let hidden = window(1)
        workspace.columns = [Column(windows: [hidden])]
        records.remember(hidden, in: workspace, contextID: 0)
        management.remove(hidden)
        let other = management.makeContext(signature: [])
        management.activateContext(other)
        XCTAssertFalse(records.restore(rediscovered(hidden), using: management, capacity: 1))
        let original = try XCTUnwrap(management.logicalSpaceContexts.first(where: { $0.id == 0 }))
        management.activateContext(original)
        XCTAssertTrue(records.restore(rediscovered(hidden), using: management, capacity: 1))
    }

    func testMatchingTitlesAndAppDoNotMatchDifferentLiveWindows() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let hidden = window(1), other = window(2)
        workspace.columns = [Column(windows: [hidden])]
        records.remember(hidden, in: workspace, contextID: 0)
        management.remove(hidden)
        XCTAssertFalse(records.restore(other, using: management, capacity: 1))
        XCTAssertTrue(records.restore(rediscovered(hidden), using: management, capacity: 1))
    }

    func testCapacityFailureDoesNotConsumeReturnRecord() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let first = window(1), second = window(2)
        workspace.columns = [Column(windows: [first, second])]
        records.remember(second, in: workspace, contextID: 0)
        management.remove(second)
        XCTAssertFalse(records.restore(rediscovered(second), using: management, capacity: 1))
        XCTAssertTrue(records.restore(rediscovered(second), using: management, capacity: 2))
    }

    func testEffectiveVisibleWidthIsRememberedWhenNoManualWidthExists() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let hidden = window(1)
        hidden.manualWidthRatio = nil
        workspace.columns = [Column(windows: [hidden])]
        records.remember(hidden, in: workspace, contextID: 0, visibleWidthRatio: 0.55)
        management.remove(hidden)
        let restored = rediscovered(hidden)
        XCTAssertTrue(records.restore(restored, using: management, capacity: 1))
        XCTAssertEqual(restored.manualWidthRatio, 0.55)
        XCTAssertEqual(workspace.columns[0].widthRatio, 0.55)
    }

    func testCloseAndQuitForgetOnlyMatchingLiveRecords() throws {
        let management = management(), records = TemporaryStripPlacements()
        let workspace = try XCTUnwrap(management.activeWorkspaceObject())
        let windows = [window(1, pid: 10), window(2, pid: 20), window(3, pid: 20), window(4, pid: 30)]
        workspace.columns = windows.map { Column(windows: [$0]) }
        for window in windows { records.remember(window, in: workspace, contextID: 0) }
        for window in windows { management.remove(window) }
        XCTAssertTrue(records.contains(windows[0].element))
        XCTAssertTrue(records.workspace(for: windows[0].element, using: management) === workspace)
        records.forget(windows[0].element)
        XCTAssertFalse(records.contains(windows[0].element))
        XCTAssertNil(records.workspace(for: windows[0].element, using: management))
        records.forget(pid: 20)
        for window in windows.prefix(3) {
            XCTAssertFalse(records.restore(rediscovered(window), using: management, capacity: 1))
        }
        XCTAssertTrue(records.restore(rediscovered(windows[3]), using: management, capacity: 1))
    }
}
