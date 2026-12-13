import Foundation
import LatinIME

/// FUTO's on-device transformer language model (llama.cpp / ggml), used for next-word
/// prediction and to correct typed and swiped words with context. Use from one queue.
public final class TransformerLM: @unchecked Sendable {
    let raw: UnsafeMutableRawPointer

    public init?(path: String) {
        guard let p = lime_lm_open(path) else { return nil }
        raw = p
    }
    deinit { lime_lm_close(raw) }

    public enum Confidence: String, Sendable { case autocorrect, uncertain, clueless, none = "" }

    public struct Result: Sendable {
        public var words: [(word: String, probability: Float)]
        public var confidence: Confidence
    }

    /// context: the text before the word being typed. partial: the typed letters (empty for
    /// next-word prediction). xs/ys: touch points per letter in layout pixels (-1 if unknown).
    public func suggest(context: String, partial: String, swipe: Bool = false,
                        xs: [Int32] = [], ys: [Int32] = [], layout: SpatialLayout? = nil,
                        autocorrectThreshold: Float = 18, banned: [String] = []) -> Result {
        let maxOut = 3
        let stride = Int(LIME_MAX_WORD) * 4
        let words = UnsafeMutablePointer<CChar>.allocate(capacity: maxOut * stride)
        words.initialize(repeating: 0, count: maxOut * stride)
        defer { words.deallocate() }
        var probs = [Float](repeating: 0, count: maxOut)
        var mode = [CChar](repeating: 0, count: 16)
        let cBanned = banned.map { strdup($0) }
        defer { cBanned.forEach { free($0) } }
        let n = cBanned.map { UnsafePointer($0) }.withUnsafeBufferPointer { bp in
            lime_lm_suggest(raw, layout?.raw, context, partial.isEmpty ? nil : partial, swipe ? 1 : 0,
                            xs, ys, Int32(min(xs.count, ys.count)), autocorrectThreshold,
                            bp.baseAddress, Int32(bp.count), words, &probs, &mode, Int32(maxOut))
        }
        var out: [(String, Float)] = []
        for i in 0..<Int(n) {
            // The model returns words with their trailing space; drop it and duplicates.
            let w = String(cString: words + i * stride).trimmingCharacters(in: .whitespaces)
            if !w.isEmpty, !out.contains(where: { $0.0 == w }) { out.append((w, probs[i])) }
        }
        return Result(words: out, confidence: Confidence(rawValue: String(cString: mode)) ?? .none)
    }

    /// Re-ranks dictionary candidates using the sentence so far.
    public func rescore(context: String, words: [String], scores: [Int32]) -> [Int32] {
        guard !words.isEmpty else { return [] }
        // FUTO's rescorer normalises by (max - min); equal scores would divide by zero.
        guard let mx = scores.max(), let mn = scores.min(), mx > mn else { return scores }
        let c = words.map { strdup($0) }
        defer { c.forEach { free($0) } }
        var out = [Int32](repeating: 0, count: words.count)
        c.map { UnsafePointer($0) }.withUnsafeBufferPointer { bp in
            lime_lm_rescore(raw, context, bp.baseAddress, scores, Int32(words.count), &out)
        }
        return out
    }
}
