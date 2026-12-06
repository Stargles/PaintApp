import Foundation

/// **The film's own undo history: whole-film snapshots, one per gesture** (FILM_AND_SOUND.md §3.2).
///
/// A `FilmEdit` is a few kilobytes of plain values, so a step is simply the film as it was — no inverse
/// operations to keep in step with the edits. `perform` runs an edit on a copy: an edit that throws leaves
/// the film and both stacks untouched, and one that changes nothing records nothing.
nonisolated struct FilmHistory {
    private(set) var film: FilmEdit
    private(set) var undoStack: [FilmEdit] = []
    private(set) var redoStack: [FilmEdit] = []
    /// The most steps kept; the oldest goes first.
    let limit: Int

    static let defaultLimit = 200

    init(film: FilmEdit, limit: Int = FilmHistory.defaultLimit) {
        precondition(limit > 0, "An undo history holds at least one step.")
        self.film = film
        self.limit = limit
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Applies `edit` as one undoable step and returns its result.
    @discardableResult
    mutating func perform<Result>(_ edit: (inout FilmEdit) throws -> Result) rethrows -> Result {
        var edited = film
        let result = try edit(&edited)
        guard edited != film else { return result }
        undoStack.append(film)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
        film = edited
        return result
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(film)
        film = previous
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(film)
        film = next
        return true
    }
}
