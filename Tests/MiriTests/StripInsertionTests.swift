import Foundation
import XCTest
@testable import miri

final class StripInsertionTests: XCTestCase {
    private func snapshot(_ apps: [String], active: Int, visible: [Int]? = nil, recent: [Int] = []) -> StripSnapshot {
        StripSnapshot(
            tiles: apps.enumerated().map { index, app in
                StripSnapshot.Tile(id: UUID(), app: app, x: CGFloat(index * 100), width: 100)
            },
            active: active,
            visible: visible ?? Array(apps.indices),
            recent: recent,
            viewportWidth: 300,
            offset: 0
        )
    }

    private func expect(_ snapshot: StripSnapshot, app: String, anchor: Int, index: Int, edge: StripEdge, file: StaticString = #filePath, line: UInt = #line) {
        guard let result = snapshot.insertion(for: app) else {
            XCTFail("Expected placement", file: file, line: line)
            return
        }
        XCTAssertEqual(result.anchor, anchor, file: file, line: line)
        XCTAssertEqual(result.index, index, file: file, line: line)
        XCTAssertEqual(result.edge, edge, file: file, line: line)
    }

    func testThreeWindowsUnrelatedAndSameAppAtEachFocusPosition() {
        let apps = ["A", "B", "C"]
        expect(snapshot(apps, active: 0), app: "X", anchor: 0, index: 1, edge: .left)
        expect(snapshot(apps, active: 1), app: "X", anchor: 1, index: 1, edge: .center)
        expect(snapshot(apps, active: 2), app: "X", anchor: 2, index: 2, edge: .right)
        expect(snapshot(apps, active: 0), app: "A", anchor: 0, index: 1, edge: .left)
        expect(snapshot(apps, active: 1), app: "B", anchor: 1, index: 2, edge: .center)
        expect(snapshot(apps, active: 2), app: "C", anchor: 2, index: 2, edge: .right)
    }

    func testVisibleUnfocusedAppTakesPrecedenceOverFocus() {
        let strip = snapshot(["A", "B", "C"], active: 1)
        expect(strip, app: "A", anchor: 0, index: 1, edge: .left)
        expect(strip, app: "C", anchor: 2, index: 2, edge: .right)
        expect(snapshot(["A", "B", "C"], active: 0), app: "C", anchor: 2, index: 2, edge: .right)
    }

    func testProtectAdjacentGroupsWithoutRegroupingSeparatedApps() {
        expect(snapshot(["A", "A", "B"], active: 0), app: "X", anchor: 0, index: 0, edge: .left)
        expect(snapshot(["A", "B", "B"], active: 2), app: "X", anchor: 2, index: 3, edge: .right)
        expect(snapshot(["A", "A", "B"], active: 1), app: "X", anchor: 1, index: 2, edge: .center)
        expect(snapshot(["A", "B", "B"], active: 1), app: "X", anchor: 1, index: 1, edge: .center)
        expect(snapshot(["A", "B", "A"], active: 1, recent: [2, 0]), app: "A", anchor: 2, index: 2, edge: .right)
        expect(snapshot(["A", "B", "A"], active: 1), app: "A", anchor: 0, index: 1, edge: .left)
        // If both sides are part of the same group, no direction avoids a split.
        expect(snapshot(["A", "A", "A"], active: 1), app: "X", anchor: 1, index: 1, edge: .center)
    }

    func testTwoVisibleWindowsAndOneVisibleWindow() {
        expect(snapshot(["A", "B"], active: 0), app: "X", anchor: 0, index: 1, edge: .left)
        expect(snapshot(["A", "B"], active: 1), app: "X", anchor: 1, index: 1, edge: .right)
        expect(snapshot(["A", "B"], active: 1), app: "A", anchor: 0, index: 1, edge: .left)
        expect(snapshot(["A", "B"], active: 0), app: "B", anchor: 1, index: 1, edge: .right)
        expect(snapshot(["A", "A"], active: 0), app: "X", anchor: 0, index: 0, edge: .left)
        expect(snapshot(["A", "A"], active: 1), app: "X", anchor: 1, index: 2, edge: .right)
        expect(snapshot(["A", "A"], active: 0), app: "A", anchor: 0, index: 1, edge: .left)
        expect(snapshot(["A", "A"], active: 1), app: "A", anchor: 1, index: 1, edge: .right)
        expect(snapshot(["A"], active: 0), app: "A", anchor: 0, index: 1, edge: .center)
        expect(snapshot(["A"], active: 0), app: "X", anchor: 0, index: 0, edge: .center)
    }

    func testOffscreenNeighborsDoNotChangeInsertionDirection() {
        let strip = snapshot(["A", "B", "B", "C"], active: 2, visible: [2])
        expect(strip, app: "A", anchor: 2, index: 2, edge: .center)
        expect(strip, app: "C", anchor: 2, index: 2, edge: .center)
        expect(strip, app: "B", anchor: 2, index: 3, edge: .center)
        XCTAssertNil(snapshot(["A", "B"], active: 0, visible: [1]).insertion(for: "X"))
        XCTAssertNil(snapshot(["A"], active: 0, visible: []).insertion(for: "A"))
    }

    func testRecencyAndFocusedMatchingAppTakePrecedence() {
        let apps = ["A", "B", "A"]
        expect(snapshot(apps, active: 0, recent: [2]), app: "A", anchor: 0, index: 1, edge: .left)
        expect(snapshot(apps, active: 1, recent: [99, 2, 0]), app: "A", anchor: 2, index: 2, edge: .right)
    }

    func testMoreThanThreeUsesVisibleOrdinal() {
        let apps = ["A", "B", "C", "D", "E"]
        expect(snapshot(apps, active: 1), app: "X", anchor: 1, index: 2, edge: .left)
        expect(snapshot(apps, active: 2), app: "X", anchor: 2, index: 2, edge: .center)
        expect(snapshot(apps, active: 3), app: "X", anchor: 3, index: 3, edge: .right)
        expect(snapshot(Array(apps.prefix(4)), active: 1), app: "X", anchor: 1, index: 2, edge: .left)
        expect(snapshot(Array(apps.prefix(4)), active: 2), app: "X", anchor: 2, index: 2, edge: .right)
    }
}
