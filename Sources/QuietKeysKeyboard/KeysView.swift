import UIKit
import KeyCore

/// Colours for light and dark keyboards.
struct KeyTheme {
    var background: UIColor
    var key: UIColor
    var specialKey: UIColor
    var keyText: UIColor
    var shadow: UIColor
    var trail: UIColor
    var accent: UIColor

    static func current(dark: Bool) -> KeyTheme {
        dark
            ? KeyTheme(background: UIColor(white: 0.08, alpha: 1), key: UIColor(white: 0.36, alpha: 1),
                       specialKey: UIColor(white: 0.22, alpha: 1), keyText: .white, shadow: UIColor(white: 0, alpha: 0.6),
                       trail: UIColor.systemTeal.withAlphaComponent(0.8), accent: .systemTeal)
            : KeyTheme(background: UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1), key: .white,
                       specialKey: UIColor(red: 0.67, green: 0.70, blue: 0.74, alpha: 1), keyText: .black,
                       shadow: UIColor(white: 0, alpha: 0.3), trail: UIColor.systemBlue.withAlphaComponent(0.7), accent: .systemBlue)
    }
}

protocol KeysViewDelegate: AnyObject {
    func keysView(_ v: KeysView, tapped key: Key, at point: CGPoint)
    func keysView(_ v: KeysView, typedAlternate text: String)
    func keysView(_ v: KeysView, swiped trail: [(x: Double, y: Double, t: Int)])
    func keysViewBackspaceRepeat(_ v: KeysView)
    func keysView(_ v: KeysView, moveCursor by: Int)
    func keysView(_ v: KeysView, moveLine by: Int)
    func keysViewTouchDown(_ v: KeysView, key: Key)
    func keysView(_ v: KeysView, trackpad active: Bool)
    func keysViewToggleSelection(_ v: KeysView)
    func keysView(_ v: KeysView, command: KeyCommand)
    /// Dragging sideways from shift selects text; began false when the finger lifts.
    func keysView(_ v: KeysView, shiftSelection began: Bool)
}

/// Draws the keys and turns touches into taps, swipes and long-presses.
final class KeysView: UIView {
    weak var delegate: KeysViewDelegate?
    var theme = KeyTheme.current(dark: false) { didSet { setNeedsDisplay() } }
    var page = KeyboardPage(rows: []) { didSet { relayout() } }
    var shiftState: ShiftState = .off { didSet { setNeedsDisplay() } }
    var swipeEnabled = true
    private(set) var placed: [PlacedKey] = []
    var onLayout: (() -> Void)?

    enum ShiftState { case off, on, locked }

    private let keyGap: CGFloat = 6
    private let rowGap: CGFloat = 11

    // Touch state
    private final class Track {
        var key: PlacedKey?
        var start: CGPoint
        var startTime: TimeInterval
        var points: [(x: Double, y: Double, t: Int)] = []
        var swiping = false
        var cursorDragging = false
        var cursorAnchorX: CGFloat = 0
        var cursorAnchorY: CGFloat = 0
        var trackpad = false          // space held: keys go blank, finger moves the cursor in 2D
        var commandKey: PlacedKey?    // sliding from space onto a key: Ctrl-style command
        var commandMode = false       // reached the top: the command map is showing
        var armedUp = false           // moving straight up from space (no cursor drag)
        var shiftSelecting = false    // dragging sideways from shift selects text
        var longPressTimer: Timer?
        var repeatTimer: Timer?
        var alternates: AlternatesPopup?
        init(start: CGPoint, time: TimeInterval) { self.start = start; self.startTime = time }
    }
    private var tracks: [ObjectIdentifier: Track] = [:]
    private let trailLayer = CAShapeLayer()
    private var preview: UILabel?
    /// Blank keys while the space bar is used as a trackpad.
    private(set) var trackpadActive = false { didSet { if oldValue != trackpadActive { setNeedsDisplay() } } }
    private var commandBubble: UILabel?
    /// While true, keys show their space-bar command under the letter; others fade.
    private(set) var commandMap = false { didSet { if oldValue != commandMap { setNeedsDisplay() } } }
    private var hoverCommandKey: Key? { didSet { if oldValue != hoverCommandKey { setNeedsDisplay() } } }
    private let tick = UIImpactFeedbackGenerator(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = false
        contentMode = .redraw
        trailLayer.fillColor = nil
        trailLayer.lineWidth = 6
        trailLayer.lineCap = .round
        trailLayer.lineJoin = .round
        layer.addSublayer(trailLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        relayout()
    }

    private func relayout() {
        placed = Geometry.place(page, width: Double(bounds.width), height: Double(bounds.height))
        trailLayer.frame = bounds
        setNeedsDisplay()
        onLayout?()
    }

    // MARK: Drawing

    private func visualRect(_ k: PlacedKey) -> CGRect {
        // Hit boxes tile the area; the drawn key is the unit-width box inside it.
        var r = CGRect(x: k.x, y: k.y, width: k.w, height: k.h)
        let rows = max(1, page.rows.count)
        let rowIndex = Int((k.y / Double(bounds.height) * Double(rows)).rounded(.down))
        if rowIndex < page.rows.count {
            let row = page.rows[rowIndex]
            let units = page.rows.map { $0.keys.reduce(0) { $0 + $1.width } + 2 * $0.inset }.max() ?? 10
            let unit = Double(bounds.width) / units
            let total = row.keys.reduce(0) { $0 + $1.width } * unit
            let left = (Double(bounds.width) - total) / 2
            var x = left
            for key in row.keys {
                if key == k.key, abs((x + key.width * unit / 2) - k.centerX) < k.w {
                    r.origin.x = x
                    r.size.width = key.width * unit
                    break
                }
                x += key.width * unit
            }
        }
        return r.insetBy(dx: keyGap / 2, dy: rowGap / 2)
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        if commandMap { drawCommandMap(ctx); return }
        for k in placed {
            let r = visualRect(k)
            let special = !(k.key.isLetter || isPlainText(k.key) || k.key.action == .space)
            var fill = special ? theme.specialKey : theme.key
            if k.key.action == .shift, shiftState != .off { fill = theme.key }
            if k.key.action == .returnKey { fill = theme.accent }
            let path = UIBezierPath(roundedRect: r, cornerRadius: 5)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 0, color: theme.shadow.cgColor)
            fill.setFill()
            path.fill()
            ctx.restoreGState()
            if !trackpadActive {
                drawLabel(k, in: r)
                if let h = k.key.hint { drawHint(h, in: r) }
            }
        }
    }

    /// The command map: shortcut keys keep their letter with the command below it; others fade out.
    private func drawCommandMap(_ ctx: CGContext) {
        for k in placed {
            let r = visualRect(k)
            let cmd = KeyCommand.forKey(k.key)
            let hovered = cmd != nil && hoverCommandKey == k.key
            let fill: UIColor = cmd == nil ? theme.specialKey.withAlphaComponent(0.35)
                : hovered ? theme.accent : theme.accent.withAlphaComponent(0.28)
            fill.setFill()
            UIBezierPath(roundedRect: r, cornerRadius: 5).fill()
            guard let cmd else { continue }
            let fg: UIColor = hovered ? .white : theme.keyText
            let title = NSAttributedString(string: k.key.action == .backspace ? "⌫" : k.key.label.uppercased(),
                                           attributes: [.font: UIFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: fg])
            let sub = NSAttributedString(string: cmd.shortTitle,
                                         attributes: [.font: UIFont.systemFont(ofSize: 9.5, weight: .medium), .foregroundColor: fg.withAlphaComponent(0.85)])
            let tb = title.size(), sb = sub.size()
            let total = tb.height + sb.height - 2
            title.draw(at: CGPoint(x: r.midX - tb.width / 2, y: r.midY - total / 2))
            sub.draw(at: CGPoint(x: r.midX - min(sb.width, r.width - 2) / 2, y: r.midY - total / 2 + tb.height - 2))
        }
    }

    private func drawHint(_ h: String, in r: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10, weight: .medium),
                                                    .foregroundColor: theme.keyText.withAlphaComponent(0.45)]
        let s = NSAttributedString(string: h, attributes: attrs)
        let b = s.size()
        s.draw(at: CGPoint(x: r.maxX - b.width - 3, y: r.minY + 1))
    }

    private func isPlainText(_ k: Key) -> Bool {
        if case .text = k.action { return true }
        return false
    }

    private func drawLabel(_ k: PlacedKey, in r: CGRect) {
        var text = k.key.label
        var size: CGFloat = 16
        var weight: UIFont.Weight = .regular
        switch k.key.action {
        case .text(let t):
            text = t
            size = k.key.isLetter ? 23 : 21
            weight = .light
        case .shift: text = shiftState == .locked ? "⇪" : "⇧"; size = 20
        case .backspace: text = "⌫"; size = 19
        case .space: size = 15
        case .returnKey: size = 15; weight = .medium
        case .globe, .emoji, .scan: size = 19
        case .page: size = 15
        }
        let color: UIColor = k.key.action == .returnKey ? .white : theme.keyText
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        let s = NSAttributedString(string: text, attributes: attrs)
        let b = s.boundingRect(with: r.size, options: .usesLineFragmentOrigin, context: nil)
        s.draw(at: CGPoint(x: r.midX - b.width / 2, y: r.midY - b.height / 2 - (k.key.isLetter ? 1 : 0)))
    }

    // MARK: Touches

    private func key(at p: CGPoint) -> PlacedKey? {
        Geometry.key(at: Double(p.x), Double(p.y), in: placed)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if tracks.values.contains(where: { $0.trackpad }) {
                // Another finger while the space bar is a trackpad: start/finish a selection (as on iOS).
                tracks[ObjectIdentifier(t)] = Track(start: t.location(in: self), time: t.timestamp)
                tracks[ObjectIdentifier(t)]?.cursorDragging = true   // this touch types nothing
                delegate?.keysViewToggleSelection(self)
                continue
            }
            let p = t.location(in: self)
            let tr = Track(start: p, time: t.timestamp)
            tr.key = key(at: p)
            tr.points = [(Double(p.x), Double(p.y), 0)]
            tracks[ObjectIdentifier(t)] = tr
            guard let k = tr.key else { continue }
            delegate?.keysViewTouchDown(self, key: k.key)
            if k.key.isLetter || isPlainText(k.key) { showPreview(for: k) }
            if k.key.action == .backspace {
                tr.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self, weak tr] _ in
                    guard let self, let tr else { return }
                    tr.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { [weak self] _ in
                        guard let self else { return }
                        self.delegate?.keysViewBackspaceRepeat(self)
                    }
                }
            }
            if k.key.action == .space {
                tr.longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self, weak tr] _ in
                    guard let self, let tr, !tr.commandMode else { return }
                    tr.trackpad = true
                    tr.cursorDragging = true
                    tr.cursorAnchorX = tr.points.last.map { CGFloat($0.x) } ?? tr.start.x
                    tr.cursorAnchorY = tr.points.last.map { CGFloat($0.y) } ?? tr.start.y
                    self.trackpadActive = true
                    self.delegate?.keysView(self, trackpad: true)
                }
            }
            if !k.key.alternates.isEmpty {
                tr.longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self, weak tr] _ in
                    guard let self, let tr, !tr.swiping else { return }
                    self.hidePreview()
                    tr.alternates = AlternatesPopup(key: k, in: self, theme: self.theme)
                }
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks[ObjectIdentifier(t)] else { continue }
            let p = t.location(in: self)
            let ms = Int((t.timestamp - tr.startTime) * 1000)
            tr.points.append((Double(p.x), Double(p.y), ms))
            if let pop = tr.alternates { pop.update(with: convert(p, to: pop.superview)); continue }
            let dx = p.x - tr.start.x, dy = p.y - tr.start.y
            let dist = hypot(dx, dy)
            // Space bar: drag sideways moves the cursor; hold for a 2D trackpad;
            // slide up onto a key for a command (Z undo, C copy, V paste...).
            if tr.key?.key.action == .space {
                if tr.trackpad {
                    let stepX: CGFloat = 8, stepY: CGFloat = 24
                    let mx = Int((p.x - tr.cursorAnchorX) / stepX)
                    if mx != 0 { delegate?.keysView(self, moveCursor: mx); tr.cursorAnchorX += CGFloat(mx) * stepX }
                    let my = Int((p.y - tr.cursorAnchorY) / stepY)
                    if my != 0 { delegate?.keysView(self, moveLine: my); tr.cursorAnchorY += CGFloat(my) * stepY }
                    continue
                }
                // Straight up arms the command map (and rules out cursor dragging for this touch).
                if !tr.cursorDragging, !tr.armedUp, dy < -14, abs(dy) > abs(dx) * 1.2 {
                    tr.armedUp = true
                    tr.longPressTimer?.invalidate()
                }
                if tr.armedUp, !tr.commandMode {
                    // Reaching the top row opens the command map.
                    let rowH = bounds.height / CGFloat(max(1, page.rows.count))
                    if p.y < rowH {
                        tr.commandMode = true
                        commandMap = true
                        tick.impactOccurred()
                    }
                    showCommandBubble(nil, at: p, armed: !tr.commandMode)
                    continue
                }
                if tr.commandMode {
                    let k = key(at: p)
                    let cmd = k.flatMap { KeyCommand.forKey($0.key) }
                    if cmd != nil, k?.key != hoverCommandKey { UISelectionFeedbackGenerator().selectionChanged() }
                    tr.commandKey = cmd == nil ? nil : k
                    hoverCommandKey = cmd == nil ? nil : k?.key
                    showCommandBubble(cmd, at: p)
                    continue
                }
                if !tr.cursorDragging, abs(dx) > 18, abs(dx) > abs(dy) * 1.5 {
                    tr.cursorDragging = true
                    tr.longPressTimer?.invalidate()
                    tr.cursorAnchorX = p.x
                }
                if tr.cursorDragging {
                    let step: CGFloat = 9
                    let moved = Int((p.x - tr.cursorAnchorX) / step)
                    if moved != 0 { delegate?.keysView(self, moveCursor: moved); tr.cursorAnchorX += CGFloat(moved) * step }
                }
                continue
            }
            // Shift or backspace: drag sideways to select text; further extends, back shrinks.
            // A new drag continues an existing selection.
            if let a = tr.key?.key.action, a == .shift || a == .backspace {
                if !tr.shiftSelecting, abs(dx) > 14, abs(dx) > abs(dy) {
                    tr.shiftSelecting = true
                    tr.repeatTimer?.invalidate()
                    tr.cursorAnchorX = p.x
                    tick.impactOccurred()
                    delegate?.keysView(self, shiftSelection: true)
                }
                if tr.shiftSelecting {
                    let step: CGFloat = 9
                    let moved = Int((p.x - tr.cursorAnchorX) / step)
                    if moved != 0 { delegate?.keysView(self, moveCursor: moved); tr.cursorAnchorX += CGFloat(moved) * step }
                }
                continue
            }
            if !tr.swiping, swipeEnabled, tracks.count == 1, let k = tr.key, k.key.isLetter,
               dist > max(24, CGFloat(k.w) * 0.6) {
                tr.swiping = true
                tr.longPressTimer?.invalidate()
                hidePreview()
            }
            if !tr.swiping, let k = tr.key, !k.contains(Double(p.x), Double(p.y)), (k.key.isLetter || isPlainText(k.key)) {
                // Sliding to a neighbouring key before release: retarget (like the system keyboard).
                if let nk = key(at: p), nk.key.isLetter || isPlainText(nk.key) { tr.key = nk; showPreview(for: nk) }
            }
            if tr.swiping { drawTrail(tr.points) }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            tr.longPressTimer?.invalidate()
            tr.repeatTimer?.invalidate()
            hidePreview()
            if let pop = tr.alternates {
                if let s = pop.selected { delegate?.keysView(self, typedAlternate: s) }
                pop.removeFromSuperview()
                continue
            }
            if tr.swiping {
                trailLayer.path = nil
                delegate?.keysView(self, swiped: tr.points)
                continue
            }
            if tr.trackpad { endTrackpadIfIdle(); continue }
            if tr.commandMode {
                hideCommandBubble()
                commandMap = false
                hoverCommandKey = nil
                if let k = tr.commandKey, let cmd = KeyCommand.forKey(k.key) { delegate?.keysView(self, command: cmd) }
                continue
            }
            if tr.armedUp { hideCommandBubble(); continue }   // let go before the top: cancelled
            if tr.shiftSelecting { delegate?.keysView(self, shiftSelection: false); continue }
            if tr.cursorDragging { continue }
            if let k = tr.key {
                let p = t.location(in: self)
                // Backspace that auto-repeated already acted.
                if k.key.action == .backspace, t.timestamp - tr.startTime > 0.45 { continue }
                delegate?.keysView(self, tapped: k.key, at: k.contains(Double(p.x), Double(p.y)) ? p : CGPoint(x: k.centerX, y: k.centerY))
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            tr.longPressTimer?.invalidate()
            tr.repeatTimer?.invalidate()
            tr.alternates?.removeFromSuperview()
        }
        trailLayer.path = nil
        hidePreview()
        hideCommandBubble()
        commandMap = false
        hoverCommandKey = nil
        endTrackpadIfIdle()
    }

    private func endTrackpadIfIdle() {
        guard trackpadActive, !tracks.values.contains(where: { $0.trackpad }) else { return }
        trackpadActive = false
        delegate?.keysView(self, trackpad: false)
    }

    private func showCommandBubble(_ cmd: KeyCommand?, at p: CGPoint, armed: Bool = false) {
        let l = commandBubble ?? {
            let l = UILabel()
            l.textAlignment = .center
            l.font = .systemFont(ofSize: 15, weight: .semibold)
            l.layer.cornerRadius = 10
            l.layer.masksToBounds = true
            addSubview(l)
            commandBubble = l
            return l
        }()
        l.text = cmd.map { "⌘ " + $0.title } ?? (armed ? "↑ Keep going to the top" : "Slide to a command")
        l.backgroundColor = cmd == nil ? theme.specialKey : theme.accent
        l.textColor = cmd == nil ? theme.keyText : .white
        let w = l.intrinsicContentSize.width + 24
        // Sits in the suggestion bar so it never covers the keys.
        l.frame = CGRect(x: min(max(4, p.x - w / 2), bounds.width - w - 4), y: -40, width: w, height: 32)
        l.isHidden = false
    }

    private func hideCommandBubble() { commandBubble?.isHidden = true }

    private func drawTrail(_ pts: [(x: Double, y: Double, t: Int)]) {
        let path = UIBezierPath()
        let recent = pts.suffix(80)
        guard let f = recent.first else { return }
        path.move(to: CGPoint(x: f.x, y: f.y))
        for p in recent.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
        trailLayer.strokeColor = theme.trail.cgColor
        trailLayer.path = path.cgPath
    }

    // MARK: Key preview

    private func showPreview(for k: PlacedKey) {
        let r = visualRect(k)
        // The preview may rise into the suggestion bar, but not above the keyboard's top edge (-44).
        let label = preview ?? {
            let l = UILabel()
            l.textAlignment = .center
            l.layer.cornerRadius = 8
            l.layer.masksToBounds = true
            addSubview(l)
            preview = l
            return l
        }()
        label.backgroundColor = theme.key
        label.textColor = theme.keyText
        label.font = .systemFont(ofSize: 30)
        label.text = k.key.label
        label.frame = CGRect(x: r.midX - max(r.width, 40) / 2, y: max(-44, r.minY - 54), width: max(r.width, 40), height: 50)
        label.isHidden = false
    }

    private func hidePreview() { preview?.isHidden = true }
}

/// Long-press popup listing a key's alternatives; the finger picks one by sliding.
final class AlternatesPopup: UIView {
    private var labels: [UILabel] = []
    private let items: [String]
    private(set) var selected: String?
    private let theme: KeyTheme

    init(key: PlacedKey, in host: UIView, theme: KeyTheme) {
        items = key.key.alternates + (key.key.alternates.contains(key.key.label) ? [] : [key.key.label])
        self.theme = theme
        let w: CGFloat = 34, h: CGFloat = 46
        let total = CGFloat(items.count) * w
        var x = CGFloat(key.centerX) - w / 2
        x = min(max(4, x), host.bounds.width - total - 4)
        let y = max(-44, CGFloat(key.y) - h - 2)
        super.init(frame: CGRect(x: x, y: y, width: total, height: h))
        backgroundColor = theme.key
        layer.cornerRadius = 8
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 3
        layer.shadowOffset = .zero
        for (i, s) in items.enumerated() {
            let l = UILabel(frame: CGRect(x: CGFloat(i) * w, y: 0, width: w, height: h))
            l.text = s
            l.textAlignment = .center
            l.font = .systemFont(ofSize: 22)
            l.textColor = theme.keyText
            l.layer.cornerRadius = 6
            l.layer.masksToBounds = true
            addSubview(l)
            labels.append(l)
        }
        host.addSubview(self)
        highlight(0)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(with p: CGPoint) {
        let local = convert(p, from: superview)
        let i = Int(local.x / (bounds.width / CGFloat(items.count)))
        highlight(min(max(i, 0), items.count - 1))
    }

    private func highlight(_ i: Int) {
        selected = items[i]
        for (j, l) in labels.enumerated() {
            l.backgroundColor = j == i ? theme.accent : .clear
            l.textColor = j == i ? .white : theme.keyText
        }
    }
}
