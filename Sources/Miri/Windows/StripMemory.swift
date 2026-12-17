import Foundation

/// Local to the workspace. History can suggest focus and a center tie-break,
/// but never supplies a scroll offset for removal.
@MainActor
final class StripMemory {
    private(set) var recent: [UUID] = []

    private struct Shape: Equatable {
        let columns: [UUID]
        var rows: [[ObjectIdentifier]]
        let widths: [CGFloat]
        let viewportWidth: CGFloat
        let alignment: FocusAlignment

        @MainActor
        init(_ strip: StripSnapshot, _ workspace: Workspace, _ alignment: FocusAlignment) {
            columns = strip.tiles.map(\.id)
            rows = workspace.columns.map { $0.windows.map(ObjectIdentifier.init) }
            widths = strip.tiles.map(\.width)
            viewportWidth = strip.viewportWidth
            self.alignment = alignment
        }
    }

    private struct Insertion {
        let id: UUID
        let prior: StripHistoryHint
        let shape: Shape
        let expectedOffset: CGFloat
    }

    // Discovery cannot confer focus. More than one tile can arrive in a
    // scan; only record the one confirmed by a fresh AX read.
    private struct Candidate {
        let before: StripSnapshot
        let pin: StripPin
        let created = ProcessInfo.processInfo.systemUptime
        var isRecent: Bool { ProcessInfo.processInfo.systemUptime - created < 1.5 }
    }
    private var candidates: [Candidate] = []
    private var pendingView: (shape: Shape, offset: CGFloat)?
    private var returns: [Insertion] = []

    func noteFocus(in workspace: Workspace) {
        guard workspace.columns.indices.contains(workspace.activeColumn) else {
            recent.removeAll()
            invalidate()
            return
        }
        let id = workspace.columns[workspace.activeColumn].id
        if let prior = candidates.last?.before, prior.tiles[prior.active].id != id { clearCandidates() }
        if let last = returns.last, last.id != id { returns.removeAll() }
        guard recent.first != id else { return }
        let live = Set(workspace.columns.map(\.id))
        recent.removeAll { $0 == id || !live.contains($0) }
        recent.insert(id, at: 0)
    }

    private func clearCandidates() {
        candidates.removeAll()
        pendingView = nil
    }

    func invalidate() {
        clearCandidates()
        returns.removeAll()
    }

    func rememberInsertion(_ pin: StripPin, in workspace: Workspace, before: StripSnapshot,
                           after: StripSnapshot, alignment: FocusAlignment, focused: Bool) {
        let shape = Shape(after, workspace, alignment)
        if focused {
            clearCandidates()
            push(pin, before: before, shape: shape, offset: after.offset)
        } else {
            candidates.append(Candidate(before: before, pin: pin))
            if candidates.count > 16 { candidates.removeFirst() }
            pendingView = (shape, after.offset)
        }
    }

    private func push(_ pin: StripPin, before: StripSnapshot, shape: Shape, offset: CGFloat) {
        let prior = StripHistoryHint(focus: before.tiles[before.active].id, anchor: before.tiles[pin.slot].id)
        returns.append(Insertion(id: pin.column, prior: prior, shape: shape, expectedOffset: offset))
        if returns.count > 16 { returns.removeFirst() }
    }

    func adopt(_ id: UUID, in workspace: Workspace, strip: StripSnapshot, alignment: FocusAlignment,
               resolve: (StripSnapshot, StripPin) -> CGFloat) -> CGFloat? {
        defer { clearCandidates() }
        guard let pendingView, let candidate = candidates.last(where: { $0.pin.column == id }),
              candidate.isRecent,
              pendingView.shape == Shape(strip, workspace, alignment),
              abs(pendingView.offset - strip.offset) < 0.001 else { return nil }
        let offset = resolve(candidate.before, candidate.pin)
        push(candidate.pin, before: candidate.before, shape: pendingView.shape, offset: offset)
        return offset
    }

    var hasPendingInsertion: Bool { candidates.last?.isRecent == true }

    func awaitingFocus(of column: UUID) -> Bool {
        candidates.contains { $0.pin.column == column && $0.isRecent }
    }

    /// A later row in the same unhide batch completes an inserted stack.
    /// Update the expected rows without accepting scroll, width or order changes.
    func didRestoreRow(_ row: ManagedWindow, in workspace: Workspace, strip: StripSnapshot, alignment: FocusAlignment) {
        returns.removeAll()
        guard let pendingView else { return }
        let shape = Shape(strip, workspace, alignment)
        var prior = shape
        prior.rows = shape.rows.map { $0.filter { $0 != ObjectIdentifier(row) } }
        guard prior == pendingView.shape else {
            clearCandidates()
            return
        }
        self.pendingView = (shape, pendingView.offset)
    }

    func takeRemovalHint(in workspace: Workspace, strip: StripSnapshot, removed: Set<Int>,
                         alignment: FocusAlignment) -> StripHistoryHint? {
        clearCandidates()
        guard removed.count == 1, removed.contains(strip.active), let last = returns.last,
              last.id == strip.tiles[strip.active].id, last.shape == Shape(strip, workspace, alignment),
              abs(last.expectedOffset - strip.offset) < 0.001 else {
            returns.removeAll()
            return nil
        }
        return returns.removeLast().prior
    }
}
