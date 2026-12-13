import Foundation

/// The bits of UITextDocumentProxy the engine needs (a fake one is used in Linux tests).
public protocol TextProxy: AnyObject {
    var before: String? { get }
    var after: String? { get }
    func insert(_ text: String)
    func deleteBackward()
}

/// What the suggestion bar shows.
public struct Candidates: Equatable, Sendable {
    public var words: [String] = []
    /// Index of the word autocorrect would pick on space (bold), if any.
    public var autocorrectIndex: Int? = nil
    /// True when these are next-word predictions (nothing typed).
    public var isPrediction = false
    public init(words: [String] = [], autocorrectIndex: Int? = nil, isPrediction: Bool = false) {
        self.words = words; self.autocorrectIndex = autocorrectIndex; self.isPrediction = isPrediction
    }
}

public struct InputSettings: Sendable {
    public var autocorrect = true
    public var autoCapitalize = true
    public var doubleSpacePeriod = true
    public var useLanguageModel = true
    public var blockOffensive = true
    public init() {}
}

/// Typing logic: tracks the word being composed with its touch points, asks the engine and LM for
/// candidates, autocorrects on space/punctuation, and commits swipes.
public final class InputEngine {
    public var settings = InputSettings()
    public private(set) var composing = ""
    var points: [InputPoint] = []
    public private(set) var candidates = Candidates()

    public var suggester: Suggester?
    public var userDictionary: Dictionary?
    public var lm: TransformerLM?
    public var spatial: SpatialLayout?
    /// Layout pixels per point, to convert touches for the engine.
    public var scale: Double = 2

    /// Undo info for the last autocorrection or swipe: (inserted text, original text).
    var lastCorrection: (inserted: String, original: String)?
    var lastWasSwipe = false
    /// Set when the user undid an autocorrection: leave this word alone on the next space.
    var keepTyped = false

    public init() {}

    // MARK: Context helpers

    static let wordChars: CharacterSet = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: "'’-"))

    /// The text before the word being composed, trimmed to the last few sentences.
    func contextBefore(_ proxy: TextProxy) -> String {
        var b = proxy.before ?? ""
        if !composing.isEmpty, b.hasSuffix(composing) { b.removeLast(composing.count) }
        return String(b.suffix(320))  // stays well inside the LM's 384-token context
    }

    /// Previous words for the n-gram engine, most recent first; "" marks a sentence start.
    func previousWords(_ text: String) -> [String] {
        var words: [String] = []
        var cur = ""
        for ch in text.reversed() {
            if ch.unicodeScalars.allSatisfy({ Self.wordChars.contains($0) }) { cur.insert(ch, at: cur.startIndex); continue }
            if !cur.isEmpty { words.append(cur); cur = "" }
            if ".!?\n".contains(ch) { words.append(""); break }
            if words.count >= 3 { break }
        }
        if !cur.isEmpty { words.append(cur) }
        if words.count < 3, words.last != "" { words.append("") }
        return Array(words.prefix(3))
    }

    /// Whether the next letter should be uppercase.
    public func wantsCapital(_ proxy: TextProxy) -> Bool {
        guard settings.autoCapitalize, composing.isEmpty else { return false }
        let b = proxy.before ?? ""
        let trimmed = b.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return true }
        guard b.last == " " || b.last == "\n" else { return b.last == "\n" }
        return ".!?\n".contains(trimmed.last!)
    }

    /// Re-reads the word around the cursor (after the user moves the cursor or the app changes text).
    public func resync(_ proxy: TextProxy) {
        let b = proxy.before ?? ""
        var w = ""
        for ch in b.reversed() {
            guard ch.unicodeScalars.allSatisfy({ Self.wordChars.contains($0) }) else { break }
            w.insert(ch, at: w.startIndex)
        }
        if w != composing {
            composing = w
            points = []   // touch positions unknown for text we didn't type
        }
        lastCorrection = nil
    }

    // MARK: Key handling

    /// A typed character. x/y in points relative to the key area (nil if unknown).
    public func type(_ text: String, x: Double?, y: Double?, proxy: TextProxy) {
        let isWordChar = text.unicodeScalars.allSatisfy { Self.wordChars.contains($0) } && !text.isEmpty
        if isWordChar {
            // Typing right after a swipe that auto-inserted a space? Glue punctuation-free letters as a new word.
            composing += text
            let code = Int32(text.lowercased().unicodeScalars.first!.value)
            if let x, let y { points.append(InputPoint(x: Int32(x * scale), y: Int32(y * scale), code: code)) }
            else { points.append(InputPoint(x: -1, y: -1, code: code)) }
            proxy.insert(text)
            lastCorrection = nil
            lastWasSwipe = false
            return
        }
        // Separator: autocorrect the composing word first.
        let isSpace = text == " "
        if isSpace, settings.doubleSpacePeriod, composing.isEmpty, let b = proxy.before, b.hasSuffix(" "),
           b.count >= 2, let prev = b.dropLast().last, prev.isLetter || prev.isNumber {
            proxy.deleteBackward()
            proxy.insert(". ")
            finishWord()
            return
        }
        if !isSpace, lastWasSwipe, let b = proxy.before, b.hasSuffix(" "), ".,?!:;".contains(text) {
            proxy.deleteBackward()   // "word ." -> "word."
        }
        commitComposing(proxy, autocorrect: settings.autocorrect)
        proxy.insert(text)
        lastWasSwipe = false
    }

    public func backspace(proxy: TextProxy) {
        if let c = lastCorrection, let b = proxy.before, b.hasSuffix(c.inserted) {
            // Undo the autocorrection / swipe: put the original back (without the trailing space).
            for _ in 0..<c.inserted.count { proxy.deleteBackward() }
            proxy.insert(c.original)
            lastCorrection = nil
            resync(proxy)
            points = []
            keepTyped = true
            return
        }
        lastCorrection = nil
        proxy.deleteBackward()
        if !composing.isEmpty {
            composing.removeLast()
            if !points.isEmpty { points.removeLast() }
        } else {
            resync(proxy)
        }
    }

    func finishWord() { composing = ""; points = []; keepTyped = false }

    /// Commits the composing word, replacing it with the autocorrect choice when confident.
    func commitComposing(_ proxy: TextProxy, autocorrect: Bool) {
        defer { finishWord() }
        guard !composing.isEmpty else { lastCorrection = nil; return }
        if autocorrect, !keepTyped, let i = candidates.autocorrectIndex, i < candidates.words.count {
            let target = candidates.words[i]
            if target != composing {
                replaceComposing(with: target, proxy)
                lastCorrection = (target + " ", composing)
                return
            }
        }
        lastCorrection = nil
    }

    func replaceComposing(with word: String, _ proxy: TextProxy) {
        let b = proxy.before ?? ""
        let n = b.hasSuffix(composing) ? composing.count : 0
        for _ in 0..<n { proxy.deleteBackward() }
        proxy.insert(word)
    }

    /// The user tapped a candidate.
    public func pick(_ index: Int, proxy: TextProxy) {
        guard index < candidates.words.count else { return }
        let word = candidates.words[index]
        if candidates.isPrediction || composing.isEmpty {
            if let b = proxy.before, let last = b.last, !last.isWhitespace, last.isLetter || last.isNumber { proxy.insert(" ") }
            proxy.insert(word + " ")
        } else {
            let original = composing
            replaceComposing(with: word, proxy)
            proxy.insert(" ")
            lastCorrection = word == original ? nil : (word + " ", original)
        }
        finishWord()
        lastWasSwipe = false
    }

    // MARK: Swipe

    /// Snapshot for decoding a swipe off the main thread.
    public struct SwipeRequest: Sendable {
        public var input: [InputPoint]
        public var context: String
        public var previous: [String]
    }

    /// Main thread: commit any composing word and capture the swipe's context.
    public func beginSwipe(_ trail: [(x: Double, y: Double, t: Int)], proxy: TextProxy) -> SwipeRequest {
        commitComposing(proxy, autocorrect: settings.autocorrect)
        let input = trail.map { InputPoint(x: Int32($0.x * scale), y: Int32($0.y * scale), time: Int32($0.t), code: -1) }
        let ctx = contextBefore(proxy)
        return SwipeRequest(input: input, context: ctx, previous: previousWords(ctx))
    }

    /// Engine queue: decode the swipe into ranked words.
    public func decodeSwipe(_ r: SwipeRequest) -> [String] {
        guard let s = suggester, let spatial, r.input.count >= 2 else { return [] }
        var seen = Set<String>()
        let decoded = s.suggest(input: r.input, layout: spatial, previous: r.previous, gesture: true)
            .filter { seen.insert($0.word.lowercased()).inserted }
        var results = decoded.map(\.word)
        if settings.useLanguageModel, let lm, decoded.count > 1 {
            // The LM only breaks near-ties: candidates within 25% of the score range of the best
            // decode can be reordered; a clearly better swipe match keeps its place.
            let top = Array(decoded.prefix(8))
            let range = Double(top.first!.score) - Double(top.map(\.score).min()!)
            let close = top.filter { range <= 0 || Double(top.first!.score - $0.score) < 0.25 * range }
            if close.count > 1 {
                let rescored = lm.rescore(context: r.context, words: close.map(\.word), scores: close.map(\.score))
                let reordered = zip(close.map(\.word), rescored).sorted { $0.1 > $1.1 }.map(\.0)
                results = reordered + results.filter { !reordered.contains($0) }
            }
        }
        return results
    }

    /// Main thread: insert the best swipe result and offer the alternatives.
    public func commitSwipe(_ results: [String], capitalize: Bool, proxy: TextProxy) {
        guard var word = results.first else { return }
        let cap: (String) -> String = { capitalize ? $0.prefix(1).uppercased() + $0.dropFirst() : $0 }
        word = cap(word)
        if let b = proxy.before, let last = b.last, last.isLetter || last.isNumber || ".,?!:;".contains(last) { proxy.insert(" ") }
        proxy.insert(word + " ")
        lastCorrection = nil
        lastWasSwipe = true
        finishWord()
        let alts = results.dropFirst().prefix(2).map(cap)
        candidates = Candidates(words: [word] + alts, autocorrectIndex: nil, isPrediction: false)
        swipeAlternatives = (word, Array(alts))
    }

    /// Convenience for tests: swipe synchronously.
    public func swipe(_ trail: [(x: Double, y: Double, t: Int)], capitalize: Bool, proxy: TextProxy) {
        let r = beginSwipe(trail, proxy: proxy)
        commitSwipe(decodeSwipe(r), capitalize: capitalize, proxy: proxy)
    }

    /// After a swipe, tapping an alternative replaces the swiped word.
    var swipeAlternatives: (inserted: String, alts: [String])?

    public func pickAfterSwipe(_ index: Int, proxy: TextProxy) -> Bool {
        guard lastWasSwipe, let sa = swipeAlternatives, index < candidates.words.count else { return false }
        let word = candidates.words[index]
        if let b = proxy.before, b.hasSuffix(sa.inserted + " ") {
            for _ in 0..<(sa.inserted.count + 1) { proxy.deleteBackward() }
            proxy.insert(word + " ")
        }
        swipeAlternatives = nil
        lastWasSwipe = false
        return true
    }

    // MARK: Candidates

    /// Snapshot of the typing state for computing candidates off the main thread.
    public struct CandidateRequest: Sendable {
        public var context: String
        public var composing: String
        public var points: [InputPoint]
        public var generation: Int
    }
    public private(set) var generation = 0

    /// Main thread. Returns nil when the bar should keep showing swipe alternatives.
    public func request(_ proxy: TextProxy) -> CandidateRequest? {
        generation += 1
        if lastWasSwipe { return nil }
        return CandidateRequest(context: contextBefore(proxy), composing: composing, points: points, generation: generation)
    }

    /// Engine queue: compute the candidates for a snapshot.
    public func compute(_ r: CandidateRequest) -> Candidates {
        let ctx = r.context
        if r.composing.isEmpty {
            guard settings.useLanguageModel, let lm else { return Candidates() }
            let res = lm.suggest(context: ctx, partial: "")
            return Candidates(words: res.words.map(\.word), isPrediction: true)
        }
        var words: [String] = []
        var autoIndex: Int?
        let typed = r.composing
        let points = r.points
        if settings.useLanguageModel, let lm, typed.count < 40 {
            let res = lm.suggest(context: ctx, partial: typed, xs: points.map(\.x), ys: points.map(\.y), layout: spatial)
            words = res.words.map(\.word)
            if res.confidence == .autocorrect, let first = words.first, first != typed { autoIndex = 0 }
        }
        if let s = suggester {
            let input = points.count == typed.count ? points : typed.lowercased().unicodeScalars.map { InputPoint(x: -1, y: -1, code: Int32($0.value)) }
            let res = s.suggest(input: input, layout: spatial, previous: previousWords(ctx))
            for w in res.prefix(5).map(\.word) where !words.contains(w) { words.append(w) }
            if !words.isEmpty, autoIndex == nil, settings.useLanguageModel == false || lm == nil,
               let top = res.first, top.word.lowercased() != typed.lowercased(),
               dictionaryKnows(top.word), !dictionaryKnows(typed), top.score > 0 {
                autoIndex = words.firstIndex(of: top.word)
            }
        }
        if typed.first?.isUppercase == true {
            words = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        }
        var list = [typed]
        for w in words where w != typed && !list.contains(w) { list.append(w) }
        list = Array(list.prefix(3))
        if let a = autoIndex, a < words.count { autoIndex = list.firstIndex(of: words[a]) } else { autoIndex = nil }
        return Candidates(words: list, autocorrectIndex: autoIndex, isPrediction: false)
    }

    /// Main thread: accept computed candidates if nothing changed since the request.
    @discardableResult
    public func apply(_ c: Candidates, for r: CandidateRequest) -> Bool {
        guard r.generation == generation else { return false }
        candidates = c
        return true
    }

    /// Synchronous version (tests).
    public func refresh(_ proxy: TextProxy) -> Candidates {
        guard let r = request(proxy) else { return candidates }
        apply(compute(r), for: r)
        return candidates
    }

    /// Clears what the bar shows (e.g. after the field changes).
    public func clearCandidates() { candidates = Candidates() }

    func dictionaryKnows(_ w: String) -> Bool {
        if let s = suggester, s.dictionary.probability(of: w) >= 0 || s.dictionary.probability(of: w.lowercased()) >= 0 { return true }
        if let u = userDictionary, u.probability(of: w) >= 0 { return true }
        return false
    }

    /// Clears the post-swipe state (e.g. when the user types a key).
    public func clearSwipeState() { lastWasSwipe = false; swipeAlternatives = nil }
}
