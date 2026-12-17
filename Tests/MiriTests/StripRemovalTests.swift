import Foundation
import XCTest
@testable import miri

final class StripRemovalTests: XCTestCase {
    private func snapshot(
        _ apps: [String], visible: [Int] = [1, 2, 3], active: Int,
        recent: [Int] = [], widths: [CGFloat]? = nil
    ) -> StripSnapshot {
        let sizes = widths ?? Array(repeating: CGFloat(100), count: apps.count)
        var origin: CGFloat = 0
        let offset = sizes.prefix(visible.first ?? 0).reduce(0, +)
        let tiles = apps.enumerated().map { index, app in
            defer { origin += sizes[index] }
            return StripSnapshot.Tile(id: UUID(), app: app, x: origin - offset, width: sizes[index])
        }
        return StripSnapshot(tiles: tiles, active: active, visible: visible, recent: recent,
                             viewportWidth: visible.reduce(0) { $0 + sizes[$1] }, offset: offset)
    }

    private func assertDecision(
        _ state: StripSnapshot, removing: Set<Int>, focus: Int, pin: Int, slot: Int,
        edge: StripEdge, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let result = try XCTUnwrap(state.removal(of: removing), file: file, line: line)
        XCTAssertEqual(result.focus, focus, file: file, line: line)
        XCTAssertEqual(result.pin.column, state.tiles[pin].id, file: file, line: line)
        XCTAssertEqual(result.pin.slot, slot, file: file, line: line)
        XCTAssertEqual(result.pin.edge, edge, file: file, line: line)
        XCTAssertFalse(removing.contains(result.focus), file: file, line: line)
    }

    func testFocusedEdgesRefillFromOutsideWithoutMovingOppositeSide() throws {
        let apps = ["D", "A", "B", "C", "E"]
        try assertDecision(snapshot(apps, active: 1), removing: [1], focus: 0, pin: 3, slot: 3, edge: .right)
        try assertDecision(snapshot(apps, active: 3), removing: [3], focus: 4, pin: 1, slot: 1, edge: .left)
    }

    func testUnrelatedCenterPullsRight() throws {
        try assertDecision(snapshot(["D", "A", "B", "C", "E"], active: 2),
                           removing: [2], focus: 3, pin: 3, slot: 2, edge: .center)
    }

    func testCenterPrefersOnlyAdjacentSameAppAndLeftOnTie() throws {
        for apps in [["D", "A", "A", "B", "E"], ["D", "A", "A", "A", "E"]] {
            try assertDecision(snapshot(apps, active: 2), removing: [2], focus: 1, pin: 1, slot: 2, edge: .center)
        }
        try assertDecision(snapshot(["D", "A", "B", "B", "E"], active: 2),
                           removing: [2], focus: 3, pin: 3, slot: 2, edge: .center)
    }

    func testSurvivingFocusPreservesItsOwnCoordinateOverDefaultCenterDirection() throws {
        let apps = ["D", "A", "B", "C", "E"]
        try assertDecision(snapshot(apps, active: 1), removing: [2], focus: 1, pin: 1, slot: 1, edge: .left)
        try assertDecision(snapshot(apps, active: 3), removing: [2], focus: 3, pin: 3, slot: 3, edge: .right)
        try assertDecision(snapshot(apps, active: 2), removing: [1], focus: 2, pin: 2, slot: 2, edge: .center)
        try assertDecision(snapshot(apps, active: 2), removing: [3], focus: 2, pin: 2, slot: 2, edge: .center)
    }

    func testNeighborSiblingReceivesFocusWithoutMovingIt() throws {
        try assertDecision(snapshot(["D", "A", "A", "E"], visible: [1, 2], active: 1),
                           removing: [1], focus: 2, pin: 2, slot: 2, edge: .right)
        try assertDecision(snapshot(["D", "A", "A", "E"], visible: [1, 2], active: 2),
                           removing: [2], focus: 1, pin: 1, slot: 1, edge: .left)
    }

    func testSeparatedSameAppDoesNotReceiveSiblingPreference() throws {
        try assertDecision(snapshot(["D", "A", "B", "A", "E"], active: 1, recent: [3]),
                           removing: [1], focus: 0, pin: 3, slot: 3, edge: .right)
        try assertDecision(snapshot(["D", "A", "B", "A", "E"], active: 3, recent: [1]),
                           removing: [3], focus: 4, pin: 1, slot: 1, edge: .left)
    }

    func testEdgeRemovalKeepsContiguousGroupStationary() throws {
        try assertDecision(snapshot(["D", "C", "A", "A", "B"], active: 1),
                           removing: [1], focus: 0, pin: 3, slot: 3, edge: .right)
        try assertDecision(snapshot(["A", "B", "B", "C", "D"], active: 3),
                           removing: [3], focus: 4, pin: 1, slot: 1, edge: .left)
    }

    func testTwoVisibleWindowsDoNotPullInOffscreenSiblingAcrossOppositeEdge() throws {
        try assertDecision(snapshot(["D", "B", "A", "A"], visible: [1, 2], active: 1),
                           removing: [1], focus: 0, pin: 2, slot: 2, edge: .right)
        try assertDecision(snapshot(["A", "A", "B", "D"], visible: [1, 2], active: 2),
                           removing: [2], focus: 3, pin: 1, slot: 1, edge: .left)
    }

    func testCenterBetweenTwoSiblingsPrefersMostRecentlyFocused() throws {
        try assertDecision(snapshot(["D", "A", "A", "A", "E"], active: 2, recent: [2, 3, 1]),
                           removing: [2], focus: 3, pin: 3, slot: 2, edge: .center)
    }

    func testHistoryCannotPullOffscreenFocusAcrossSurvivors() throws {
        let state = snapshot(["D", "X", "A", "B", "C"], active: 1)
        let hint = StripHistoryHint(focus: state.tiles[4].id, anchor: state.tiles[2].id)
        let result = try XCTUnwrap(state.removal(of: [1], history: hint))
        XCTAssertEqual(result.focus, 0)
        XCTAssertEqual(result.pin.column, state.tiles[3].id)
        XCTAssertEqual(result.pin.slot, 3)
    }

    func testEdgeFallbackWithoutOutwardSurvivors() throws {
        try assertDecision(snapshot(["A", "B", "C", "D"], visible: [0, 1, 2], active: 0),
                           removing: [0], focus: 1, pin: 1, slot: 0, edge: .left)
        try assertDecision(snapshot(["D", "A", "B", "C"], visible: [1, 2, 3], active: 3),
                           removing: [3], focus: 2, pin: 2, slot: 3, edge: .right)
    }

    func testAdjacentBatchRemovalsKeepVisibleSurvivorStationary() throws {
        try assertDecision(snapshot(["D", "E", "A", "A", "B", "C"], visible: [2, 3, 4], active: 3),
                           removing: [2, 3], focus: 1, pin: 4, slot: 4, edge: .right)
        try assertDecision(snapshot(["C", "B", "A", "A", "D", "E"], active: 2),
                           removing: [2, 3], focus: 4, pin: 1, slot: 1, edge: .left)
    }

    func testSeparatedBatchHolesFillFromBothSidesAroundSurvivingFocus() throws {
        try assertDecision(snapshot(["C", "A", "B", "A", "D"], active: 2),
                           removing: [1, 3], focus: 2, pin: 2, slot: 2, edge: .center)
    }

    func testAllVisibleRemovedUsesSurvivingRecencyWithoutDependingOnSetOrder() throws {
        let state = snapshot(["D", "E", "A", "A", "A", "B", "C"], visible: [2, 3, 4], active: 3,
                             recent: [3, 4, 5, 1])
        try assertDecision(state, removing: [2, 3, 4], focus: 5, pin: 5, slot: 3, edge: .center)
        try assertDecision(state, removing: Set([4, 2, 3]), focus: 5, pin: 5, slot: 3, edge: .center)
    }

    func testAllVisibleRemovedWithoutHistoryUsesNearestSurvivorDeterministically() throws {
        try assertDecision(snapshot(["D", "A", "B", "C", "E"], active: 2),
                           removing: [1, 2, 3], focus: 0, pin: 0, slot: 2, edge: .center)
    }

    func testOffscreenRemovalsDoNotMoveSurvivingFocus() throws {
        try assertDecision(snapshot(["D", "A", "B", "C", "E"], active: 2),
                           removing: [0, 4], focus: 2, pin: 2, slot: 2, edge: .center)
    }

    func testMixedVisibleAndOffscreenBatchDoesNotPullRemovedOffscreenWindowsIn() throws {
        try assertDecision(snapshot(["A", "D", "A", "B", "C", "A", "E"], visible: [2, 3, 4], active: 3),
                           removing: [0, 2, 5], focus: 3, pin: 3, slot: 3, edge: .center)
    }

    func testWiderOutsideTileDoesNotForceSurvivorsToScroll() throws {
        // D fills A's old position, but its left 50 points are clipped. Focus
        // B so revealing D in full does not push C off the right edge.
        try assertDecision(snapshot(["D", "A", "B", "C", "E"], active: 1,
                                    widths: [250, 200, 300, 500, 100]),
                           removing: [1], focus: 2, pin: 3, slot: 3, edge: .right)
    }

    func testLoneVisibleWindowUsesCenterAndPreviousFocusHistory() throws {
        try assertDecision(snapshot(["A", "B", "C"], visible: [1], active: 1, recent: [2, 0]),
                           removing: [1], focus: 2, pin: 2, slot: 1, edge: .center)
    }

    func testEmptyAndCompleteRemovalReturnNil() {
        XCTAssertNil(snapshot([], visible: [], active: 0).removal(of: []))
        XCTAssertNil(snapshot(["A", "B"], visible: [0, 1], active: 0).removal(of: [0, 1]))
    }

    func testInvalidRemovedIndicesAreIgnored() throws {
        try assertDecision(snapshot(["A", "B"], visible: [0, 1], active: 0),
                           removing: [-1, 100], focus: 0, pin: 0, slot: 0, edge: .left)
    }
}
