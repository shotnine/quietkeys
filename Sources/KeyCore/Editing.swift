import Foundation

// MARK: - Undo / redo of the keyboard's own edits

/// One primitive edit at the cursor.
public enum EditOp: Equatable, Sendable {
    case insert(String)
    case delete(String)   // the text that was deleted backwards
}

/// Undo/redo for what the keyboard typed. Keyboards can't reach the host app's undo manager,
/// so this replays the inverse of our own inserts and deletes at the cursor.
public final class EditHistory {
    private(set) var undoStack: [[EditOp]] = []
    private(set) var redoStack: [[EditOp]] = []
    private var lastKind: Int = -1          // 0 insert-word, 1 insert-space, 2 delete
    private var lastTime: TimeInterval = 0
    public var now: () -> TimeInterval = { Date().timeIntervalSince1970 }
    public var limit = 100

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Records an edit; consecutive similar edits (one word, a run of deletes) form one step.
    public func record(_ op: EditOp) {
        let kind: Int
        switch op {
        case .insert(let t): kind = t.allSatisfy({ $0 == " " || $0 == "\n" }) ? 1 : 0
        case .delete: kind = 2
        }
        let t = now()
        // A new step starts when the kind changes (except a word followed by its space), or after a pause.
        let continues = !undoStack.isEmpty && t - lastTime < 1.5 &&
            (kind == lastKind || (lastKind == 0 && kind == 1))
        if continues {
            undoStack[undoStack.count - 1].append(op)
        } else {
            undoStack.append([op])
            if undoStack.count > limit { undoStack.removeFirst() }
        }
        lastKind = kind
        lastTime = t
        redoStack.removeAll()
    }

    /// Ends the current step (e.g. after a command or a cursor move).
    public func breakStep() { lastKind = -1 }

    public func clear() { undoStack.removeAll(); redoStack.removeAll(); lastKind = -1 }

    /// Applies the inverse of the last step. Returns false if the text no longer matches.
    @discardableResult
    public func undo(_ proxy: TextProxy) -> Bool {
        guard let step = undoStack.popLast() else { return false }
        lastKind = -1
        guard Self.apply(step.reversed().map(Self.inverse), proxy) else { return false }
        redoStack.append(step)
        return true
    }

    @discardableResult
    public func redo(_ proxy: TextProxy) -> Bool {
        guard let step = redoStack.popLast() else { return false }
        lastKind = -1
        guard Self.apply(step, proxy) else { return false }
        undoStack.append(step)
        return true
    }

    static func inverse(_ op: EditOp) -> EditOp {
        switch op {
        case .insert(let t): return .delete(t)
        case .delete(let t): return .insert(t)
        }
    }

    static func apply(_ ops: [EditOp], _ proxy: TextProxy) -> Bool {
        for op in ops {
            switch op {
            case .insert(let t): proxy.insert(t)
            case .delete(let t):
                // Only remove text that is really there, right before the cursor.
                guard (proxy.before ?? "").hasSuffix(t) else { return false }
                for _ in 0..<t.count { proxy.deleteBackward() }
            }
        }
        return true
    }
}

/// Wraps a TextProxy and records every edit into an EditHistory.
public final class RecordingProxy: TextProxy {
    public let base: TextProxy
    public let history: EditHistory
    public var recording = true

    public init(_ base: TextProxy, history: EditHistory) { self.base = base; self.history = history }
    public var before: String? { base.before }
    public var after: String? { base.after }

    public func insert(_ text: String) {
        guard !text.isEmpty else { return }
        base.insert(text)
        if recording { history.record(.insert(text)) }
    }

    public func deleteBackward() {
        let gone = base.before?.last.map(String.init) ?? ""
        base.deleteBackward()
        if recording, !gone.isEmpty { history.record(.delete(gone)) }
    }
}

// MARK: - Cursor and selection helpers

public enum TextNav {
    /// Character offset to move the cursor one line up (-1) or down (+1), keeping the column.
    /// Works on hard line breaks; returns 0 when there is no line in that direction.
    public static func lineOffset(before: String, after: String, direction: Int) -> Int {
        let b = Array(before), a = Array(after)
        let lineStart = b.lastIndex(of: "\n").map { $0 + 1 } ?? 0
        let column = b.count - lineStart
        if direction < 0 {
            guard lineStart > 0 else { return 0 }
            let prevEnd = lineStart - 1                        // index of the "\n"
            let prevStart = b[..<prevEnd].lastIndex(of: "\n").map { $0 + 1 } ?? 0
            let prevLen = prevEnd - prevStart
            let target = prevStart + min(column, prevLen)
            return target - b.count
        } else {
            guard let nl = a.firstIndex(of: "\n") else { return 0 }
            let nextStart = nl + 1
            let nextEnd = a[nextStart...].firstIndex(of: "\n") ?? a.count
            let nextLen = nextEnd - nextStart
            return nextStart + min(column, nextLen)
        }
    }

    /// Characters to delete backwards to remove the previous word (and the spaces after it).
    public static func previousWordLength(_ before: String) -> Int {
        var n = 0
        var chars = Array(before)
        while let c = chars.last, c == " " || c == "\n" { chars.removeLast(); n += 1 }
        if let c = chars.last, !(c.isLetter || c.isNumber) { return n + 1 }
        while let c = chars.last, c.isLetter || c.isNumber || c == "'" || c == "’" { chars.removeLast(); n += 1 }
        return max(n, before.isEmpty ? 0 : 1)
    }

    /// The word around the cursor: (characters before the cursor, characters after it).
    public static func wordAround(before: String, after: String) -> (left: Int, right: Int) {
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" || c == "’" || c == "-" }
        let left = Array(before).reversed().prefix(while: isWord).count
        let right = Array(after).prefix(while: isWord).count
        return (left, right)
    }
}

/// A selection the keyboard keeps itself (keyboards can't set the host app's selection).
/// Apps only show the keyboard the text near the cursor (often just the current line), so the
/// selected text is collected from what the cursor actually passes over, not read back afterwards.
/// `offset` is the signed distance from the anchor to the cursor: > 0 means the cursor is after it.
public struct VirtualSelection: Equatable, Sendable {
    public private(set) var offset: Int = 0
    public var active = false
    /// The selected characters in document order (anchor→cursor, or cursor→anchor when offset < 0).
    public private(set) var chars: [Character] = []
    public init() {}

    public var isEmpty: Bool { offset == 0 }
    public var text: String { String(chars) }

    /// Records a cursor move of `n` characters (negative = left) that crossed `crossed`
    /// (in document order, exactly |n| characters).
    public mutating func moved(by n: Int, crossed: String) {
        let c = Array(crossed)
        guard n != 0, c.count == abs(n) else { return }
        if n > 0 {
            if offset >= 0 { chars += c }
            else {
                // Shrinking a backward selection from its start; may flip past the anchor.
                let k = min(n, chars.count)
                chars.removeFirst(k)
                if n > k { chars = Array(c.suffix(n - k)) }
            }
        } else {
            if offset <= 0 { chars = c + chars }
            else {
                let k = min(-n, chars.count)
                chars.removeLast(k)
                if -n > k { chars = Array(c.prefix(-n - k)) }
            }
        }
        offset += n
    }

    /// Undoes the last `n` recorded characters of a move that turned out not to happen.
    public mutating func revert(by n: Int) {
        guard n != 0 else { return }
        if n > 0, offset > 0 { chars.removeLast(min(n, chars.count)) }
        else if n < 0, offset < 0 { chars.removeFirst(min(-n, chars.count)) }
        offset -= n
    }

    /// Kept for callers that only know the visible context (used when nothing was recorded).
    public func text(before: String, after: String) -> String {
        if !chars.isEmpty || offset == 0 { return text }
        if offset > 0 { return String(before.suffix(offset)) }
        return String(after.prefix(-offset))
    }

    /// Removes the selected text: deleteBackward works across lines even when the context is partial.
    @discardableResult
    public mutating func delete(_ proxy: TextProxy, moveCursor: (Int) -> Void) -> Int {
        let n = abs(offset)
        if offset < 0 { moveCursor(n) }        // go to the far end, then delete backwards
        for _ in 0..<n { proxy.deleteBackward() }
        self = VirtualSelection()
        return n
    }
}

// MARK: - Space-bar command gestures

/// What sliding from the space bar onto a key does, like Ctrl/Cmd shortcuts on a computer.
public enum KeyCommand: String, CaseIterable, Sendable {
    case undo, redo, cut, copy, paste, selectAll, selectWord, deleteWord, lineStart, lineEnd, textStart, textEnd

    public var title: String {
        switch self {
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .cut: return "Cut"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .selectAll: return "Select All"
        case .selectWord: return "Select Word"
        case .deleteWord: return "Delete Word"
        case .lineStart: return "Line Start"
        case .lineEnd: return "Line End"
        case .textStart: return "Start of Text"
        case .textEnd: return "End of Text"
        }
    }

    /// Short label shown under the key while the command map is up.
    public var shortTitle: String {
        switch self {
        case .undo: return "undo"
        case .redo: return "redo"
        case .cut: return "cut"
        case .copy: return "copy"
        case .paste: return "paste"
        case .selectAll: return "all"
        case .selectWord: return "word"
        case .deleteWord: return "del word"
        case .lineStart: return "home"
        case .lineEnd: return "end"
        case .textStart: return "top"
        case .textEnd: return "bottom"
        }
    }

    /// The command for a key: letters by name (so it works on AZERTY/QWERTZ too), backspace = delete word.
    public static func forKey(_ key: Key) -> KeyCommand? {
        switch key.action {
        case .backspace: return .deleteWord
        case .text(let t):
            switch t.lowercased() {
            case "z": return .undo
            case "y": return .redo
            case "x": return .cut
            case "c": return .copy
            case "v": return .paste
            case "a": return .selectAll
            case "s", "w": return .selectWord
            case "h": return .lineStart
            case "e": return .lineEnd
            case "q": return .textStart
            case "p": return .textEnd
            default: return nil
            }
        default: return nil
        }
    }
}
