import Foundation
import KeyCore

func vm(_ key: String) -> String {
    (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8))?.split(separator: "\n").first { $0.hasPrefix(key) }.map(String.init) ?? ""
}
if ProcessInfo.processInfo.environment["MEMTEST"] != nil {
    print("start", vm("VmRSS"))
    let d = Dictionary(path: "../Sources/QuietKeysKeyboard/Resources/dicts/main_en.dict")!
    print("dict", vm("VmRSS"), d.size)
    let m = TransformerLM(path: "../Sources/QuietKeysKeyboard/Resources/models/ml4_q6_k.gguf")!
    print("lm open", vm("VmRSS"))
    _ = m.suggest(context: "I would like a cup of", partial: "")
    print("after predict", vm("VmRSS"), vm("VmHWM"))
    if let f = try? String(contentsOfFile: "/proc/self/smaps_rollup", encoding: .utf8) { print(f.split(separator: "\n").filter { $0.hasPrefix("Rss") || $0.hasPrefix("Private_Dirty") || $0.hasPrefix("Shared_Clean") || $0.hasPrefix("Private_Clean") }.joined(separator: " | ")) }
    exit(0)
}
// A synthetic QWERTY at 1000x400 px to drive the engine.
let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
let kw: Int32 = 100, kh: Int32 = 100
var boxes: [KeyBox] = []
var centre: [Character: (Int32, Int32)] = [:]
for (r, row) in rows.enumerated() {
    let off = Int32(r) * kw / 2
    for (i, ch) in row.enumerated() {
        let x = off + Int32(i) * kw, y = Int32(r) * kh
        boxes.append(KeyBox(x: x, y: y, w: kw, h: kh, code: Int32(ch.unicodeScalars.first!.value)))
        centre[ch] = (x + kw / 2, y + kh / 2)
    }
}
boxes.append(KeyBox(x: 250, y: 300, w: 500, h: 100, code: 32))
let layout = SpatialLayout(width: 1000, height: 400, commonKeyWidth: kw, commonKeyHeight: kh, keys: boxes)
let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "../Sources/QuietKeysKeyboard/Resources/dicts/main_en.dict"
guard let dict = Dictionary(path: path) else { print("FAIL open \(path)"); exit(1) }
let s = Suggester(dictionary: dict, locale: "en_US")
print("p(hello) =", dict.probability(of: "hello"))

func typed(_ w: String, jitter: Int32 = 0) -> [InputPoint] {
    w.map { ch in let c = centre[ch]!; return InputPoint(x: c.0 + jitter, y: c.1, code: Int32(ch.unicodeScalars.first!.value)) }
}
func show(_ label: String, _ r: [Suggestion]) { print(label, r.prefix(6).map { "\($0.word)(\($0.score))" }.joined(separator: " ")) }
var ok = true
let t1 = s.suggest(input: typed("helo"), layout: layout, previous: [""])
show("typed helo:", t1); ok = ok && t1.prefix(4).contains { $0.word == "hello" || $0.word == "Hello" }
let t2 = s.suggest(input: typed("thw"), layout: layout, previous: ["of"])
show("typed thw after 'of':", t2); ok = ok && t2.prefix(3).contains { $0.word == "the" }
let p = s.suggest(input: [], layout: layout, previous: ["thank"])
show("predict after 'thank':", p); // The main dicts carry no n-grams; predictions come from the transformer LM.

// Gesture: a polyline through h-e-l-o sampled every ~20px, 10ms apart.
func swipe(_ w: String) -> [InputPoint] {
    let pts = w.map { centre[$0]! }
    var out: [InputPoint] = []; var t: Int32 = 0
    for i in 0..<pts.count - 1 {
        let (a, b) = (pts[i], pts[i + 1])
        let d = max(1, Int(hypot(Double(b.0 - a.0), Double(b.1 - a.1)) / 20))
        for k in 0..<d {
            let f = Double(k) / Double(d)
            out.append(InputPoint(x: a.0 + Int32(Double(b.0 - a.0) * f), y: a.1 + Int32(Double(b.1 - a.1) * f), time: t, code: -1)); t += 10
        }
    }
    out.append(InputPoint(x: pts.last!.0, y: pts.last!.1, time: t, code: -1))
    return out
}
let g = s.suggest(input: swipe("helo"), layout: layout, previous: [""], gesture: true)
show("swipe h-e-l-o:", g); ok = ok && g.prefix(3).contains { $0.word.lowercased() == "hello" }
let g2 = s.suggest(input: swipe("keyboard"), layout: layout, previous: ["the"], gesture: true)
show("swipe keyboard:", g2); ok = ok && g2.prefix(3).contains { $0.word == "keyboard" }

guard let user = Dictionary(emptyFor: "en_US") else { print("FAIL user dict"); exit(1) }
user.add("Shotnine", probability: 200)
print("learned word probability:", user.probability(of: "Shotnine"))
ok = ok && user.probability(of: "Shotnine") > 0
// Transformer LM
let lmPath = "../Sources/QuietKeysKeyboard/Resources/models/ml4_q6_k.gguf"
if let lm = TransformerLM(path: lmPath) {
    let t0 = Date()
    let r1 = lm.suggest(context: "Thank", partial: "")
    print("LM predict after 'Thank':", r1.words.map(\.word), r1.confidence, String(format: "%.0fms", Date().timeIntervalSince(t0) * 1000))
    ok = ok && r1.words.contains { $0.word == "you" }
    let r2 = lm.suggest(context: "I would like a cup of", partial: "")
    print("LM predict after 'a cup of':", r2.words.map(\.word))
    let xs = Array("cofee").map { centre[$0]!.0 }, ys = Array("cofee").map { centre[$0]!.1 }
    let t1 = Date()
    let r3 = lm.suggest(context: "I would like a cup of", partial: "cofee", xs: xs, ys: ys, layout: layout)
    print("LM correct 'cofee':", r3.words.map(\.word), r3.confidence, String(format: "%.0fms", Date().timeIntervalSince(t1) * 1000))
    ok = ok && r3.words.contains { $0.word == "coffee" }
    let rs = lm.rescore(context: "I went to the", words: ["stone", "stove", "store"], scores: [300, 250, 200])
    print("LM rescore stone/stove/store:", rs); ok = ok && rs[2] > rs[0]
} else { print("FAIL open LM"); ok = false }
// InputEngine with a fake text field
final class FakeField: TextProxy {
    var text = ""
    var before: String? { text }
    var after: String? { "" }
    func insert(_ t: String) { text += t }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
}
let field = FakeField()
let eng = InputEngine()
eng.suggester = s
eng.spatial = layout
eng.scale = 1
eng.lm = TransformerLM(path: lmPath)
func typeWord(_ w: String) {
    for ch in w {
        if let c = centre[Character(ch.lowercased())] { eng.type(String(ch), x: Double(c.0), y: Double(c.1), proxy: field) }
        else { eng.type(String(ch), x: nil, y: nil, proxy: field) }
        _ = eng.refresh(field)
    }
}
print("capital at start:", eng.wantsCapital(field))
typeWord("I would like a cup of cofee")
print("candidates for 'cofee':", eng.candidates)
eng.type(" ", x: nil, y: nil, proxy: field)
print("after space: [\(field.text)]")
ok = ok && field.text == "I would like a cup of coffee "
eng.backspace(proxy: field)
print("after backspace (undo): [\(field.text)]")
ok = ok && field.text == "I would like a cup of cofee"
eng.type(" ", x: nil, y: nil, proxy: field)
let pred = eng.refresh(field)
print("prediction:", pred.words)
eng.pick(0, proxy: field)
print("after pick: [\(field.text)]")
let dbg = s.suggest(input: swipe("keyboard"), layout: layout, previous: ["for", "cofee", "of"], gesture: true).prefix(6)
print("debug decode:", dbg.map { "\($0.word)(\($0.score))" })
print("debug rescore:", eng.lm!.rescore(context: field.text, words: dbg.map(\.word), scores: dbg.map(\.score)))
eng.swipe(swipe("keyboard").map { (Double($0.x), Double($0.y), Int($0.time)) }, capitalize: false, proxy: field)
print("after swipe: [\(field.text)] cands:", eng.candidates.words)
ok = ok && field.text.hasSuffix(" keyboard ")
eng.type(" ", x: nil, y: nil, proxy: field)
print("double space: [\(field.text)]", eng.wantsCapital(field))
// Editing: history, navigation, selection, commands
do {
    let f = FakeField()
    let h = EditHistory()
    var clock = 0.0
    h.now = { clock }
    let rp = RecordingProxy(f, history: h)
    for ch in "hello " { rp.insert(String(ch)); clock += 0.1 }
    for ch in "world" { rp.insert(String(ch)); clock += 0.1 }
    h.undo(f); print("undo1: [\(f.text)]"); ok = ok && f.text == "hello "
    h.undo(f); print("undo2: [\(f.text)]"); ok = ok && f.text == ""
    h.redo(f); h.redo(f); print("redo2: [\(f.text)]"); ok = ok && f.text == "hello world"
    rp.deleteBackward(); rp.deleteBackward(); h.undo(f); print("undo delete: [\(f.text)]"); ok = ok && f.text == "hello world"
    ok = ok && TextNav.lineOffset(before: "abc\nde", after: "f\nxy", direction: -1) == -4  // "de|" col 2 -> "ab|c"
    ok = ok && TextNav.lineOffset(before: "abc\nde", after: "f\nxy", direction: 1) == 4    // -> "xy|"
    ok = ok && TextNav.lineOffset(before: "one", after: "", direction: -1) == 0
    ok = ok && TextNav.previousWordLength("hi there  ") == 7
    ok = ok && TextNav.previousWordLength("end.") == 1
    let w = TextNav.wordAround(before: "say hel", after: "lo world"); ok = ok && w.left == 3 && w.right == 2
    var sel = VirtualSelection(); sel.active = true
    let g = FakeField(); g.text = "hello world"
    sel = VirtualSelection(); sel.active = true; sel.moved(by: 5, crossed: "world")
    ok = ok && sel.text == "world"
    sel.delete(g, moveCursor: { _ in }); ok = ok && g.text == "hello "
    // Multi-line: forward over "ab\ncd", back 2, past the anchor and back.
    var m = VirtualSelection(); m.active = true
    m.moved(by: 2, crossed: "ab"); m.moved(by: 1, crossed: "\n"); m.moved(by: 2, crossed: "cd")
    ok = ok && m.text == "ab\ncd" && m.offset == 5
    m.moved(by: -2, crossed: "cd"); ok = ok && m.text == "ab\n"
    m.moved(by: -5, crossed: "xyab\n"); ok = ok && m.text == "xy" && m.offset == -2
    m.moved(by: 3, crossed: "xya"); ok = ok && m.text == "a" && m.offset == 1
    m.revert(by: 1); ok = ok && m.offset == 0 && m.text == ""
    print("multi-line selection:", ok)
    ok = ok && KeyCommand.forKey(Key(.text("Z"))) == .undo && KeyCommand.forKey(Key(.text("c"))) == .copy && KeyCommand.forKey(Key(.backspace)) == .deleteWord
    let qw = KeyboardLayout.qwerty.page(.letters, shifted: false, showGlobe: false, returnLabel: "return")
    let q = qw.rows[0].keys[0]; print("q hint:", q.hint ?? "-", q.alternates); ok = ok && q.hint == "1" && q.alternates.first == "1"
    let e = qw.rows[0].keys[2]; print("e alternates:", e.alternates); ok = ok && e.alternates.first == "3" && e.alternates.contains("é")
    print("editing checks:", ok)
}

// Whisper (optional sample: Dev/samples/*.f32 or the path in WHISPER_SAMPLE)
let sample = ProcessInfo.processInfo.environment["WHISPER_SAMPLE"] ?? ""
if !sample.isEmpty, let data = FileManager.default.contents(atPath: sample),
   let w = Whisper(path: "../Sources/QuietKeys/Resources/whisper_tiny_en_acft_q8_0.bin") {
    let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    let t0 = Date()
    let text = w.transcribe(floats) ?? "<nil>"
    print("whisper:", text, String(format: "(%.1fs for %.1fs audio)", Date().timeIntervalSince(t0), Double(floats.count) / 16000))
    ok = ok && text.lowercased().contains("ask not what your country")
}
print(ok ? "ALL OK" : "SOME CHECKS FAILED")
exit(ok ? 0 : 1)
