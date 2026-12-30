import Foundation

/// A temporary list of spoken observations. Nothing is read from the screen
/// or written to disk. A successful paste never arms or emits Return.
struct Observations {
    private(set) var notes: [String] = []
    private var removed: [String] = []
    private(set) var pasted = false
    var canRedo: Bool { !removed.isEmpty }
    var text: String {
        notes.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }
    var canPaste: Bool { !notes.isEmpty && !pasted }
    mutating func add(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        notes.append(value)
        removed.removeAll()
        pasted = false
    }
    mutating func undo() {
        guard let last = notes.popLast() else { return }
        removed.append(last)
        pasted = false
    }
    mutating func redo() {
        guard let last = removed.popLast() else { return }
        notes.append(last)
        pasted = false
    }
    mutating func markPasted() { if canPaste { pasted = true } }
}
