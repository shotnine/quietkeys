import Foundation
import LatinIME

/// A suggestion from the dictionary engine.
public struct Suggestion: Equatable, Sendable {
    public var word: String
    public var score: Int32
    public var kind: Int32
    public init(word: String, score: Int32, kind: Int32) { self.word = word; self.score = score; self.kind = kind }
    /// Kind bits from LatinIME's SuggestedWordInfo.
    public var isTypedWord: Bool { (kind & 0xFF) == 0 }
}

/// One touch point of typed or swiped input, in layout pixels.
public struct InputPoint: Sendable {
    public var x: Int32, y: Int32, time: Int32, code: Int32
    public init(x: Int32, y: Int32, time: Int32 = 0, code: Int32) { self.x = x; self.y = y; self.time = time; self.code = code }
}

/// Key rectangles for the engine's spatial model.
public struct KeyBox: Sendable {
    public var x: Int32, y: Int32, w: Int32, h: Int32, code: Int32
    public init(x: Int32, y: Int32, w: Int32, h: Int32, code: Int32) { self.x = x; self.y = y; self.w = w; self.h = h; self.code = code }
}

public final class Dictionary: @unchecked Sendable {
    let raw: OpaquePointer
    public let size: Int64
    public init?(path: String) {
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, let d = lime_dict_open(path, 0, size) else { return nil }
        raw = d; self.size = size
    }
    /// An empty updatable dictionary (learned words).
    public init?(emptyFor locale: String) {
        guard let d = lime_dict_create_empty(locale) else { return nil }
        raw = d; size = 0
    }
    deinit { lime_dict_close(raw) }

    public func probability(of word: String) -> Int {
        let cps = word.codePoints
        return Int(lime_dict_probability(raw, cps, Int32(cps.count)))
    }
    @discardableResult public func add(_ word: String, probability: Int = 100, beginningOfSentence: Bool = false) -> Bool {
        let cps = word.codePoints
        return lime_dict_add_word(raw, cps, Int32(cps.count), Int32(probability), beginningOfSentence)
    }
    @discardableResult public func remove(_ word: String) -> Bool {
        let cps = word.codePoints
        return lime_dict_remove_word(raw, cps, Int32(cps.count))
    }
}

public final class SpatialLayout: @unchecked Sendable {
    let raw: OpaquePointer
    public init(width: Int32, height: Int32, commonKeyWidth: Int32, commonKeyHeight: Int32, keys: [KeyBox]) {
        raw = lime_layout_create(width, height, commonKeyWidth, commonKeyHeight, Int32(keys.count),
                                 keys.map(\.x), keys.map(\.y), keys.map(\.w), keys.map(\.h), keys.map(\.code))
    }
    deinit { lime_layout_free(raw) }
}

/// Wraps one dictionary + traverse session. Not thread-safe: use from one queue.
public final class Suggester: @unchecked Sendable {
    public let dictionary: Dictionary
    let session: OpaquePointer
    public var blockOffensive = true

    public init(dictionary: Dictionary, locale: String) {
        self.dictionary = dictionary
        session = lime_session_create(locale, dictionary.size)
    }
    deinit { lime_session_free(session) }

    /// previous: most recent word first. An empty string marks the beginning of a sentence.
    public func suggest(input: [InputPoint], layout: SpatialLayout?, previous: [String], gesture: Bool = false) -> [Suggestion] {
        var ctx = LimeContext()
        let prev = Array(previous.prefix(Int(LIME_MAX_PREV)))
        ctx.prevCount = Int32(prev.count)
        withUnsafeMutableBytes(of: &ctx.prevWords) { buf in
            let p = buf.bindMemory(to: Int32.self)
            for (i, w) in prev.enumerated() {
                for (j, c) in w.codePoints.prefix(Int(LIME_MAX_WORD)).enumerated() { p[i * Int(LIME_MAX_WORD) + j] = c }
            }
        }
        withUnsafeMutableBytes(of: &ctx.prevLengths) { buf in
            let p = buf.bindMemory(to: Int32.self)
            for (i, w) in prev.enumerated() { p[i] = Int32(min(w.codePoints.count, Int(LIME_MAX_WORD))) }
        }
        withUnsafeMutableBytes(of: &ctx.prevIsBeginningOfSentence) { buf in
            let p = buf.bindMemory(to: Bool.self)
            for (i, w) in prev.enumerated() { p[i] = w.isEmpty }
        }
        let out = UnsafeMutablePointer<LimeResults>.allocate(capacity: 1)
        defer { out.deallocate() }
        let n = Int32(input.count)
        lime_suggest(dictionary.raw, layout?.raw, session,
                     input.map(\.x), input.map(\.y), input.map(\.time), [Int32](repeating: 0, count: input.count),
                     input.map(\.code), n, gesture, blockOffensive, &ctx, out)
        var result: [Suggestion] = []
        let r = out.pointee
        withUnsafeBytes(of: r.codePoints) { cpBuf in
            let cps = cpBuf.bindMemory(to: Int32.self)
            withUnsafeBytes(of: r.scores) { sBuf in
                let scores = sBuf.bindMemory(to: Int32.self)
                withUnsafeBytes(of: r.types) { tBuf in
                    let types = tBuf.bindMemory(to: Int32.self)
                    for i in 0..<Int(r.count) {
                        var s = ""
                        for j in 0..<Int(LIME_MAX_WORD) {
                            let c = cps[i * Int(LIME_MAX_WORD) + j]
                            if c == 0 { break }
                            if let u = Unicode.Scalar(UInt32(bitPattern: c)) { s.unicodeScalars.append(u) }
                        }
                        result.append(Suggestion(word: s, score: scores[i], kind: types[i]))
                    }
                }
            }
        }
        // The engine emits results lowest score first.
        return result.sorted { $0.score > $1.score }
    }
}

extension String {
    var codePoints: [Int32] { unicodeScalars.map { Int32(bitPattern: $0.value) } }
}
