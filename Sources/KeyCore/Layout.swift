import Foundation

/// What a key does.
public enum KeyAction: Equatable, Hashable, Sendable {
    case text(String)           // inserts text (letters, digits, punctuation)
    case shift
    case backspace
    case space
    case returnKey
    case page(KeyPage)          // switch to letters / numbers / symbols
    case globe                  // next keyboard
    case scan                   // open the scanner in the app
    case emoji
}

public enum KeyPage: String, Sendable, Hashable { case letters, numbers, symbols }

public struct Key: Equatable, Hashable, Sendable {
    public var action: KeyAction
    public var label: String
    /// Width relative to a normal letter key.
    public var width: Double
    /// Long-press alternatives (accents etc.). The first one is picked if you hold and let go.
    public var alternates: [String]
    /// Small character drawn in the key's corner: what holding the key types.
    public var hint: String?
    public init(_ action: KeyAction, label: String? = nil, width: Double = 1, alternates: [String] = [], hint: String? = nil) {
        self.action = action
        self.width = width
        self.hint = hint
        self.alternates = hint.map { h in [h] + alternates.filter { $0 != h } } ?? alternates
        if let label { self.label = label } else if case .text(let t) = action { self.label = t } else { self.label = "" }
    }
    public var isLetter: Bool {
        if case .text(let t) = action, let s = t.unicodeScalars.first, t.unicodeScalars.count == 1 {
            return CharacterSet.letters.contains(s)
        }
        return false
    }
    /// The code point the spatial model sees for this key (space and letters/punctuation only).
    public var engineCode: Int32? {
        switch action {
        case .text(let t) where t.unicodeScalars.count == 1: return Int32(t.unicodeScalars.first!.value)
        case .space: return 32
        default: return nil
        }
    }
}

public struct KeyRow: Sendable, Hashable {
    public var keys: [Key]
    /// Horizontal inset of the row in key widths (e.g. 0.5 for the second QWERTY row).
    public var inset: Double
    public init(_ keys: [Key], inset: Double = 0) { self.keys = keys; self.inset = inset }
}

/// A full keyboard page (letters, numbers or symbols) for one language layout.
public struct KeyboardPage: Sendable, Hashable {
    public var rows: [KeyRow]
    public init(rows: [KeyRow]) { self.rows = rows }
}

public struct KeyboardLayout: Sendable {
    public var id: String
    public var name: String
    public var locale: String
    public var letterRows: [[String]]
    public var alternates: [String: [String]]

    public init(id: String, name: String, locale: String, letterRows: [[String]], alternates: [String: [String]] = [:]) {
        self.id = id; self.name = name; self.locale = locale; self.letterRows = letterRows; self.alternates = alternates
    }

    /// Hold-to-type characters by position: digits on the top row, symbols below (like FUTO/Gboard).
    static let hintRows: [[String]] = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "°"],
        ["@", "#", "$", "%", "&", "-", "+", "(", ")", "/", "\\"],
        ["*", "\"", "'", ":", ";", "!", "?", ",", "_"],
    ]

    /// Long-press extras for the number and symbol pages.
    public static let symbolAlternates: [String: [String]] = [
        "0": ["°", "⁰", "∅"], "1": ["¹", "½", "⅓", "¼"], "2": ["²", "⅔"], "3": ["³", "¾"], "4": ["⁴"], "5": ["⁵"],
        "-": ["–", "—", "·"], "/": ["\\", "÷"], "$": ["€", "£", "¥", "₩", "₹", "¢"], "&": ["§"], "\"": ["“", "”", "„", "«", "»"],
        ".": ["…"], "?": ["¿"], "!": ["¡"], "'": ["‘", "’", "‚", "‹", "›"], "%": ["‰"], "*": ["×", "★"], "+": ["±"], "=": ["≠", "≈"],
        "<": ["≤", "«"], ">": ["≥", "»"], "(": ["[", "{"], ")": ["]", "}"],
    ]

    public static let englishAlternates: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"], "c": ["ç", "ć", "č"], "e": ["è", "é", "ê", "ë", "ē", "ė", "ę"],
        "i": ["î", "ï", "í", "ī", "į", "ì"], "n": ["ñ", "ń"], "o": ["ô", "ö", "ò", "ó", "œ", "ø", "ō", "õ"],
        "s": ["ß", "ś", "š"], "u": ["û", "ü", "ù", "ú", "ū"], "y": ["ÿ"], "z": ["ž", "ź", "ż"],
    ]

    public static let qwerty = KeyboardLayout(id: "qwerty", name: "English (QWERTY)", locale: "en_US",
        letterRows: [Array("qwertyuiop").map(String.init), Array("asdfghjkl").map(String.init), Array("zxcvbnm").map(String.init)],
        alternates: englishAlternates)
    public static let azerty = KeyboardLayout(id: "azerty", name: "Français (AZERTY)", locale: "fr",
        letterRows: [Array("azertyuiop").map(String.init), Array("qsdfghjklm").map(String.init), Array("wxcvbn").map(String.init)],
        alternates: englishAlternates)
    public static let qwertz = KeyboardLayout(id: "qwertz", name: "Deutsch (QWERTZ)", locale: "de",
        letterRows: [Array("qwertzuiop").map(String.init) + ["ü"], Array("asdfghjkl").map(String.init) + ["ö", "ä"], Array("yxcvbnm").map(String.init)],
        alternates: englishAlternates)
    public static let all: [KeyboardLayout] = [.qwerty, .azerty, .qwertz]

    /// Builds the page. `shifted` uppercases letters. `showGlobe` is false when iOS already shows a globe.
    public func page(_ page: KeyPage, shifted: Bool, showGlobe: Bool, returnLabel: String) -> KeyboardPage {
        let bottom: [Key] = {
            var r: [Key] = [Key(.page(page == .letters ? .numbers : .letters), label: page == .letters ? "123" : "ABC", width: 1.25)]
            if showGlobe { r.append(Key(.globe, label: "🌐", width: 1.0)) }
            r.append(Key(.emoji, label: "☺", width: 1.0))
            r.append(Key(.space, label: "space", width: showGlobe ? 4.0 : 5.0))
            r.append(Key(.text("."), label: ".", width: 1.0, alternates: [",", "?", "!", "'", "\"", "-", ":", ";", "@", "#"]))
            r.append(Key(.returnKey, label: returnLabel, width: 1.75))
            return r
        }()
        switch page {
        case .letters:
            var rows: [KeyRow] = []
            for (i, letters) in letterRows.enumerated() {
                let hints = i < Self.hintRows.count ? Self.hintRows[i] : []
                var keys = letters.enumerated().map { j, l in
                    Key(.text(shifted ? l.uppercased() : l), width: 1,
                        alternates: (alternates[l] ?? []).map { shifted ? $0.uppercased() : $0 },
                        hint: j < hints.count ? hints[j] : nil)
                }
                let maxCount = letterRows.map(\.count).max() ?? 10
                if i == letterRows.count - 1 {
                    let side = max(1.25, (Double(maxCount) - Double(letters.count)) / 2)
                    keys.insert(Key(.shift, label: "⇧", width: side), at: 0)
                    keys.append(Key(.backspace, label: "⌫", width: side))
                    rows.append(KeyRow(keys))
                } else {
                    rows.append(KeyRow(keys, inset: (Double(maxCount) - Double(letters.count)) / 2))
                }
            }
            rows.append(KeyRow(bottom))
            return KeyboardPage(rows: rows)
        case .numbers, .symbols:
            let r1 = page == .numbers ? Array("1234567890") : Array("[]{}#%^*+=")
            let r2 = page == .numbers ? ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""] : ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"]
            let r3 = [".", ",", "?", "!", "'"]
            let alt = Self.symbolAlternates
            var rows = [KeyRow(r1.map { Key(.text(String($0)), alternates: alt[String($0)] ?? []) }),
                        KeyRow(r2.map { Key(.text($0), alternates: alt[$0] ?? []) })]
            var third = r3.map { Key(.text($0), width: 1.4, alternates: alt[$0] ?? []) }
            third.insert(Key(.page(page == .numbers ? .symbols : .numbers), label: page == .numbers ? "#+=" : "123", width: 1.5), at: 0)
            third.append(Key(.backspace, label: "⌫", width: 1.5))
            rows.append(KeyRow(third))
            rows.append(KeyRow(bottom))
            return KeyboardPage(rows: rows)
        }
    }
}

/// A key with its frame, in points.
public struct PlacedKey: Sendable {
    public var key: Key
    public var x: Double, y: Double, w: Double, h: Double
    public var centerX: Double { x + w / 2 }
    public var centerY: Double { y + h / 2 }
    public func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px < x + w && py >= y && py < y + h }
}

public enum Geometry {
    /// Lays out a page in a width x height area. Keys tile the area (hit boxes include gaps).
    public static func place(_ page: KeyboardPage, width: Double, height: Double) -> [PlacedKey] {
        let rowH = height / Double(page.rows.count)
        // Unit width: the widest row (with insets) fills the width.
        let units = page.rows.map { $0.keys.reduce(0) { $0 + $1.width } + 2 * $0.inset }.max() ?? 10
        let unit = width / units
        var out: [PlacedKey] = []
        for (r, row) in page.rows.enumerated() {
            let total = row.keys.reduce(0) { $0 + $1.width } * unit
            // Rows narrower than the full width are centred; letter-row insets stay as touch area of edge keys.
            var x = (width - total) / 2
            for (i, k) in row.keys.enumerated() {
                var kx = x, kw = k.width * unit
                if i == 0 { kw += kx; kx = 0 }                         // first key's hit box reaches the left edge
                if i == row.keys.count - 1 { kw = width - kx }        // last key's reaches the right edge
                out.append(PlacedKey(key: k, x: kx, y: Double(r) * rowH, w: kw, h: rowH))
                x += k.width * unit
            }
        }
        return out
    }

    /// The nearest key to a point (the key containing it, else by distance to its box).
    public static func key(at px: Double, _ py: Double, in keys: [PlacedKey]) -> PlacedKey? {
        if let k = keys.first(where: { $0.contains(px, py) }) { return k }
        return keys.min { a, b in dist(a, px, py) < dist(b, px, py) }
    }

    static func dist(_ k: PlacedKey, _ px: Double, _ py: Double) -> Double {
        let dx = max(k.x - px, 0, px - (k.x + k.w)), dy = max(k.y - py, 0, py - (k.y + k.h))
        return dx * dx + dy * dy
    }

    /// Converts placed keys into the engine's integer pixel boxes (letters/punctuation/space only).
    public static func engineBoxes(_ keys: [PlacedKey], scale: Double) -> [KeyBox] {
        keys.compactMap { k in
            guard let code = k.key.engineCode else { return nil }
            let lower = Int32(Unicode.Scalar(UInt32(code)).map { String($0).lowercased().unicodeScalars.first!.value } ?? UInt32(code))
            return KeyBox(x: Int32(k.x * scale), y: Int32(k.y * scale), w: Int32(k.w * scale), h: Int32(k.h * scale), code: lower)
        }
    }
}
