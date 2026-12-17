import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import XCTest
@testable import miri

@MainActor
final class StripGeometryTests: XCTestCase {
    private let viewport = CGRect(x: 20, y: 30, width: 1200, height: 800)

    func testSnapshotUsesLogicalSlotsAndExcludesPartialWindows() throws {
        let (miri, workspace) = try fixture(widths: [0.5, 0.5, 0.5], active: 1, offset: 1)
        let snapshot = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        XCTAssertEqual(snapshot.visible, [1])
        XCTAssertEqual(snapshot.tiles.map(\.x), [-1, 599, 1199])
        XCTAssertEqual(snapshot.tiles.map(\.width), [600, 600, 600])
        XCTAssertEqual(snapshot.offset, 1)
        XCTAssertEqual(snapshot.active, 1)
    }

    func testExactFitsAndFractionalWidthsRemainFullyVisible() throws {
        let (miri, workspace) = try fixture(widths: [1 / 3, 1 / 3, 1 / 3], active: 1, offset: 0)
        let snapshot = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        XCTAssertEqual(snapshot.visible, [0, 1, 2])
        XCTAssertEqual(snapshot.tiles.map(\.id), workspace.columns.map(\.id))
        XCTAssertEqual(snapshot.tiles.map(\.app), workspace.columns.map { $0.activeWindow!.placementApp })
    }

    func testRecencyIgnoresMissingAndDuplicateColumns() throws {
        let (miri, workspace) = try fixture(widths: [0.5, 0.5], active: 0, offset: 0)
        let recent = [workspace.columns[1].id, UUID(), workspace.columns[0].id, workspace.columns[1].id]
        let snapshot = miri.stripSnapshot(in: workspace, viewport: viewport, recent: recent)
        XCTAssertEqual(snapshot.recent, [1, 0])
    }

    func testSnapshotUsesResolvedSmartCameraInsteadOfRawOptionalOffset() throws {
        let (miri, workspace) = try fixture(widths: [0.5], active: 0, offset: nil, alignment: .centeredSmart)
        let snapshot = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        XCTAssertEqual(snapshot.offset, -300)
        XCTAssertEqual(snapshot.tiles[0].x, 300)
        XCTAssertEqual(snapshot.visible, [0])
    }

    func testCenterInsertionPinsReplacementAndMovesRightSide() throws {
        let (miri, workspace) = try fixture(widths: Array(repeating: 1 / 3, count: 5), active: 2, offset: 400)
        let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        let incoming = column(99, width: 1 / 3)
        workspace.columns.insert(incoming, at: 2)
        let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                         pin: StripPin(column: incoming.id, slot: 2, edge: .center), focus: 2)
        XCTAssertEqual(offset, 400, accuracy: 0.000001)
        XCTAssertEqual(miri.stripMetrics(for: workspace, viewport: viewport).origins[2] - offset, 400, accuracy: 0.000001)
    }

    func testSameAppCenterInsertionMovesLeftSide() throws {
        let (miri, workspace) = try fixture(widths: Array(repeating: 1 / 3, count: 5), active: 2, offset: 400)
        let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        let incoming = column(99, width: 1 / 3)
        workspace.columns.insert(incoming, at: 3)
        let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                         pin: StripPin(column: incoming.id, slot: 2, edge: .center), focus: 3)
        XCTAssertEqual(offset, 800, accuracy: 0.000001)
        XCTAssertEqual(miri.stripMetrics(for: workspace, viewport: viewport).origins[2] - offset, 0, accuracy: 0.000001)
    }

    func testUnequalWidthPinUsesSpecifiedSlotEdge() throws {
        for (edge, expected): (StripEdge, CGFloat) in [(.left, 400), (.center, 440), (.right, 480)] {
            let (miri, workspace) = try fixture(widths: Array(repeating: 1 / 3, count: 5), active: 2, offset: 400)
            let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
            let incoming = column(99, width: 0.4)
            workspace.columns.insert(incoming, at: 2)
            let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                             pin: StripPin(column: incoming.id, slot: 2, edge: edge), focus: 2)
            XCTAssertEqual(offset, expected, accuracy: 0.000001)
        }
    }

    func testRemovingOffscreenColumnKeepsSurvivingFocusStationary() throws {
        for alignment: FocusAlignment in [.default, .centeredSmart] {
            let (miri, workspace) = try fixture(widths: Array(repeating: 1 / 3, count: 5), active: 2,
                                              offset: 400, alignment: alignment)
            let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
            let survivor = workspace.columns[2]
            workspace.columns.remove(at: 0)
            let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                             pin: StripPin(column: survivor.id, slot: 2, edge: .left), focus: 1)
            XCTAssertEqual(offset, 0, accuracy: 0.000001)
            XCTAssertEqual(miri.stripMetrics(for: workspace, viewport: viewport).origins[1] - offset, 400, accuracy: 0.000001)
        }
    }

    func testMissingSourceSideDoesNotCreateAnEmptyEdge() throws {
        for alignment: FocusAlignment in [.default, .centeredSmart] {
            let (miri, workspace) = try fixture(widths: Array(repeating: 1 / 3, count: 4), active: 0,
                                              offset: 0, alignment: alignment)
            let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
            let survivor = workspace.columns[1]
            workspace.columns.remove(at: 0)
            let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                             pin: StripPin(column: survivor.id, slot: 1, edge: .left), focus: 0)
            XCTAssertEqual(offset, 0, accuracy: 0.000001)
        }
    }

    func testSmartPairKeepsExistingBoundaryAllowance() throws {
        let (miri, workspace) = try fixture(widths: [0.67, 0.28], active: 0, offset: -60, alignment: .centeredSmart)
        let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        XCTAssertEqual(before.visible, [0, 1])
        let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                         pin: StripPin(column: workspace.columns[0].id, slot: 0, edge: .left), focus: 0)
        XCTAssertEqual(offset, -60, accuracy: 0.000001)
    }

    func testSmartSingletonAndExplicitCenteredModeStillCenterFocus() throws {
        for alignment: FocusAlignment in [.centered, .centeredSmart] {
            let (miri, workspace) = try fixture(widths: [0.5, 0.5], active: 0, offset: 0, alignment: alignment)
            let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
            let survivor = workspace.columns[0]
            workspace.columns.remove(at: 1)
            let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                             pin: StripPin(column: survivor.id, slot: 0, edge: .left), focus: 0)
            XCTAssertEqual(offset, -300, accuracy: 0.000001)
        }
    }

    func testPinCannotLeaveSelectedFocusClipped() throws {
        let (miri, workspace) = try fixture(widths: Array(repeating: 0.5, count: 4), active: 1, offset: 600)
        let before = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        let offset = miri.placementOffset(in: workspace, viewport: viewport, before: before,
                                         pin: StripPin(column: workspace.columns[1].id, slot: 1, edge: .left), focus: 3)
        XCTAssertEqual(offset, 1200, accuracy: 0.000001)
    }

    func testEmptyAndInvalidTargetsAreSafe() throws {
        let (miri, workspace) = try fixture(widths: [], active: 0, offset: nil)
        let snapshot = miri.stripSnapshot(in: workspace, viewport: viewport, recent: [])
        XCTAssertTrue(snapshot.visible.isEmpty)
        XCTAssertTrue(snapshot.tiles.isEmpty)
        let pin = StripPin(column: UUID(), slot: 0, edge: .center)
        XCTAssertEqual(miri.placementOffset(in: workspace, viewport: viewport, before: snapshot, pin: pin, focus: 0), 0)
    }

    private func column(_ id: Int32, width: CGFloat) -> Column {
        let window = ManagedWindow(element: AXUIElementCreateApplication(id), pid: id, windowID: nil,
                                   bundleID: "test.\(id)", appName: "Test", title: "Window \(id)")
        window.manualWidthRatio = width
        return Column(windows: [window])
    }

    private func fixture(
        widths: [CGFloat], active: Int, offset: CGFloat?, alignment: FocusAlignment = .default
    ) throws -> (Miri, Workspace) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("miri-strip-geometry-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json")
        var config = MiriConfig.fallback
        config.focusAlignment = alignment
        config.persistLayout = false
        config.restoreOnExit = false
        try JSONEncoder().encode(config).write(to: url)
        let previous = ProcessInfo.processInfo.environment["MIRI_CONFIG"]
        setenv("MIRI_CONFIG", url.path, 1)
        defer {
            if let previous { setenv("MIRI_CONFIG", previous, 1) } else { unsetenv("MIRI_CONFIG") }
        }
        let miri = Miri()
        let workspace = try XCTUnwrap(miri.activeWorkspaceObject())
        workspace.columns = widths.enumerated().map { column(Int32(1000 + $0.offset), width: $0.element) }
        workspace.activeColumn = active
        workspace.scrollOffset = offset
        return (miri, workspace)
    }
}
