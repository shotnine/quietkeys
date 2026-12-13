import UIKit
import KeyCore

/// Adapts UITextDocumentProxy to the engine's TextProxy.
final class ProxyAdapter: TextProxy {
    let proxy: UITextDocumentProxy
    init(_ p: UITextDocumentProxy) { proxy = p }
    var before: String? { proxy.documentContextBeforeInput }
    var after: String? { proxy.documentContextAfterInput }
    func insert(_ text: String) { proxy.insertText(text) }
    func deleteBackward() { proxy.deleteBackward() }
}

public final class KeyboardViewController: UIInputViewController, KeysViewDelegate {
    private let bar = CandidateBar()
    private let keys = KeysView()
    private var heightConstraint: NSLayoutConstraint?

    private let engine = InputEngine()
    private let engineQueue = DispatchQueue(label: "quietkeys.engine", qos: .userInteractive)
    private var engineReady = false
    private var layoutDef = KeyboardLayout.qwerty
    private var page: KeyPage = .letters
    private var shift: KeysView.ShiftState = .off
    private var lastShiftTap: TimeInterval = 0
    private var haptics = true
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private lazy var adapter = ProxyAdapter(textDocumentProxy)

    // MARK: Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        Shared.registerDefaults()
        keys.delegate = self
        keys.onLayout = { [weak self] in self?.updateSpatialLayout() }
        bar.onPick = { [weak self] i in self?.pickCandidate(i) }
        bar.onTool = { [weak self] t in self?.runTool(t) }

        for v in [bar, keys] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),
            keys.topAnchor.constraint(equalTo: bar.bottomAnchor),
            keys.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            keys.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
            keys.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
        ])
        loadSettings()
        rebuildPage()
        loadEngine()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadSettings()
        applyTheme()
        rebuildPage()
        let h: CGFloat = view.bounds.width > view.bounds.height && view.bounds.height > 0 && UIScreen.main.bounds.width > UIScreen.main.bounds.height ? 200 : 266
        if heightConstraint == nil {
            let c = view.heightAnchor.constraint(equalToConstant: h)
            c.priority = .defaultHigh
            c.isActive = true
            heightConstraint = c
        } else {
            heightConstraint?.constant = h
        }
        engine.resync(adapter)
        deliverPendingInsert()
        refreshCandidates()
    }

    public override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        heightConstraint?.constant = size.width > size.height ? 200 : 266
    }

    public override func textDidChange(_ textInput: UITextInput?) {
        applyTheme()
        rebuildPage()
    }

    public override func selectionDidChange(_ textInput: UITextInput?) {
        engine.resync(adapter)
        engine.clearSwipeState()
        refreshCandidates()
        updateShiftForContext()
    }

    // MARK: Settings & engine

    private func loadSettings() {
        let d = Shared.defaults
        var s = InputSettings()
        s.autocorrect = d.bool(forKey: Shared.Key.autocorrect)
        s.autoCapitalize = d.bool(forKey: Shared.Key.autoCapitalize)
        s.doubleSpacePeriod = d.bool(forKey: Shared.Key.doubleSpacePeriod)
        s.useLanguageModel = d.bool(forKey: Shared.Key.useLanguageModel)
        s.blockOffensive = d.bool(forKey: Shared.Key.blockOffensive)
        // Without Full Access the shared defaults are unreadable and fall back to the registered values.
        engine.settings = s
        keys.swipeEnabled = d.bool(forKey: Shared.Key.swipeTyping)
        haptics = d.bool(forKey: Shared.Key.haptics)
        let id = d.string(forKey: Shared.Key.layout) ?? "qwerty"
        let newLayout = KeyboardLayout.all.first { $0.id == id } ?? .qwerty
        if newLayout.id != layoutDef.id {
            layoutDef = newLayout
            if engineReady { loadEngine() }
        }
    }

    private func resource(_ sub: String, _ name: String) -> String? {
        let fm = FileManager.default
        for base in [Bundle.module.resourceURL, Bundle.main.resourceURL].compactMap({ $0 }) {
            let p = base.appendingPathComponent("Resources/\(sub)/\(name)").path
            if fm.fileExists(atPath: p) { return p }
            let q = base.appendingPathComponent("\(sub)/\(name)").path
            if fm.fileExists(atPath: q) { return q }
        }
        return nil
    }

    private func dictionaryName(for locale: String) -> String {
        let l = locale.lowercased()
        if l.hasPrefix("pt") { return "main_pt_br.dict" }
        for code in ["de", "es", "fr", "it", "ru"] where l.hasPrefix(code) { return "main_\(code).dict" }
        return "main_en.dict"
    }

    private func loadEngine() {
        let locale = layoutDef.locale
        let dictPath = resource("dicts", dictionaryName(for: locale))
        let lmPath = locale.hasPrefix("en") ? resource("models", "ml4_q6_k.gguf") : nil
        let wantLM = engine.settings.useLanguageModel
        engineQueue.async { [weak self] in
            guard let self else { return }
            let suggester = dictPath.flatMap { Dictionary(path: $0) }.map { Suggester(dictionary: $0, locale: locale) }
            suggester?.blockOffensive = self.engine.settings.blockOffensive
            // The transformer model is mmapped; skip it when the extension is short on memory.
            let lm: TransformerLM? = (wantLM && os_proc_available_memory_mb() > 45) ? lmPath.flatMap { TransformerLM(path: $0) } : nil
            DispatchQueue.main.async {
                self.engine.suggester = suggester
                self.engine.lm = lm
                self.engineReady = true
                self.updateSpatialLayout()
                self.refreshCandidates()
            }
        }
    }

    private func updateSpatialLayout() {
        guard !keys.placed.isEmpty else { return }
        let scale = Double(UIScreen.main.scale)
        let boxes = Geometry.engineBoxes(keys.placed, scale: scale)
        let letterKeys = keys.placed.filter { $0.key.isLetter }
        let commonW = letterKeys.first.map { Int32($0.w * scale) } ?? 60
        let commonH = letterKeys.first.map { Int32($0.h * scale) } ?? 100
        let w = Int32(keys.bounds.width * CGFloat(scale)), h = Int32(keys.bounds.height * CGFloat(scale))
        guard w > 0, h > 0, page == .letters else { return }
        engineQueue.async { [weak self] in
            let spatial = SpatialLayout(width: w, height: h, commonKeyWidth: commonW, commonKeyHeight: commonH, keys: boxes)
            DispatchQueue.main.async {
                self?.engine.spatial = spatial
                self?.engine.scale = scale
            }
        }
    }

    // MARK: Pages & theme

    private var isDark: Bool {
        switch textDocumentProxy.keyboardAppearance {
        case .dark: return true
        case .light: return false
        default: return traitCollection.userInterfaceStyle == .dark
        }
    }

    private func applyTheme() {
        let t = KeyTheme.current(dark: isDark)
        keys.theme = t
        bar.theme = t
    }

    private func returnLabel() -> String {
        switch textDocumentProxy.returnKeyType {
        case .go: return "go"
        case .search, .google, .yahoo: return "search"
        case .send: return "send"
        case .next: return "next"
        case .done: return "done"
        case .join: return "join"
        case .route: return "route"
        case .continue: return "continue"
        default: return "return"
        }
    }

    private func rebuildPage() {
        let shifted = page == .letters && shift != .off
        keys.page = layoutDef.page(page, shifted: shifted, showGlobe: needsInputModeSwitchKey, returnLabel: returnLabel())
        keys.shiftState = shift
    }

    private func updateShiftForContext() {
        guard page == .letters, shift != .locked else { return }
        let want: KeysView.ShiftState = engine.wantsCapital(adapter) && textDocumentProxy.autocapitalizationType != UITextAutocapitalizationType.none ? .on : .off
        if want != shift { shift = want; rebuildPage() }
    }

    // MARK: KeysViewDelegate

    func keysViewTouchDown(_ v: KeysView, key: Key) {
        if haptics { feedback.impactOccurred(intensity: 0.6) }
        UIDevice.current.playInputClick()
    }

    func keysView(_ v: KeysView, tapped key: Key, at point: CGPoint) {
        switch key.action {
        case .text(let t):
            engine.clearSwipeState()
            let x: Double? = page == .letters ? Double(point.x) : nil
            let y: Double? = page == .letters ? Double(point.y) : nil
            engine.type(t, x: x, y: y, proxy: adapter)
            if shift == .on { shift = .off; rebuildPage() }
            if page != .letters, t == " " || t == "'" { page = .letters; rebuildPage() }
        case .space:
            engine.clearSwipeState()
            engine.type(" ", x: nil, y: nil, proxy: adapter)
            if page != .letters { page = .letters; rebuildPage() }
        case .backspace:
            engine.clearSwipeState()
            engine.backspace(proxy: adapter)
        case .returnKey:
            engine.clearSwipeState()
            engine.type("\n", x: nil, y: nil, proxy: adapter)
        case .shift:
            let now = Date().timeIntervalSince1970
            if shift == .off { shift = .on } else if shift == .on, now - lastShiftTap < 0.35 { shift = .locked } else { shift = .off }
            lastShiftTap = now
            rebuildPage()
            return
        case .page(let p):
            page = p
            rebuildPage()
            return
        case .globe:
            advanceToNextInputMode()
            return
        case .emoji:
            showEmoji()
            return
        case .scan:
            openApp("scan/barcode")
            return
        }
        updateShiftForContext()
        refreshCandidates()
    }

    func keysView(_ v: KeysView, typedAlternate text: String) {
        engine.clearSwipeState()
        engine.type(text, x: nil, y: nil, proxy: adapter)
        if shift == .on { shift = .off; rebuildPage() }
        updateShiftForContext()
        refreshCandidates()
    }

    func keysViewBackspaceRepeat(_ v: KeysView) {
        engine.clearSwipeState()
        engine.backspace(proxy: adapter)
        if haptics { feedback.impactOccurred(intensity: 0.4) }
        refreshCandidates()
    }

    func keysView(_ v: KeysView, moveCursor by: Int) {
        textDocumentProxy.adjustTextPosition(byCharacterOffset: by)
        if haptics { feedback.impactOccurred(intensity: 0.3) }
    }

    func keysView(_ v: KeysView, swiped trail: [(x: Double, y: Double, t: Int)]) {
        guard engineReady else { return }
        let capitalize = shift != .off
        let req = engine.beginSwipe(trail, proxy: adapter)
        engineQueue.async { [weak self] in
            guard let self else { return }
            let results = self.engine.decodeSwipe(req)
            DispatchQueue.main.async {
                self.engine.commitSwipe(results, capitalize: capitalize, proxy: self.adapter)
                if self.shift == .on { self.shift = .off; self.rebuildPage() }
                self.bar.show(self.engine.candidates)
            }
        }
    }

    // MARK: Candidates

    private func refreshCandidates() {
        guard let req = engine.request(adapter) else { bar.show(engine.candidates); return }
        guard engineReady else { bar.show(Candidates()); return }
        engineQueue.async { [weak self] in
            guard let self else { return }
            let c = self.engine.compute(req)
            DispatchQueue.main.async {
                if self.engine.apply(c, for: req) { self.bar.show(c) }
            }
        }
    }

    private func pickCandidate(_ i: Int) {
        if !engine.pickAfterSwipe(i, proxy: adapter) {
            engine.pick(i, proxy: adapter)
        }
        updateShiftForContext()
        refreshCandidates()
    }

    // MARK: Tools: scanning, dictation and settings run in the app

    private func runTool(_ t: CandidateBar.Tool) {
        switch t {
        case .barcode: openApp("scan/barcode")
        case .nfc: openApp("scan/nfc")
        case .voice: openApp("dictate")
        case .settings: openApp("settings")
        case .clipboard: showClipboard()
        }
    }

    /// Text the app left for us (a scan or dictation): type it now.
    private func deliverPendingInsert() {
        guard let pending = Shared.takeInsert() else { return }
        engine.resync(adapter)
        if let b = textDocumentProxy.documentContextBeforeInput, let last = b.last, !last.isWhitespace { textDocumentProxy.insertText(" ") }
        textDocumentProxy.insertText(pending.text)
        if pending.pressReturn { textDocumentProxy.insertText("\n") }
        engine.resync(adapter)
    }

    /// Keyboard extensions can't call UIApplication.shared; walk the responder chain to reach it.
    private func openApp(_ path: String) {
        guard let url = URL(string: "\(Shared.urlScheme)://\(path)") else { return }
        if !hasFullAccess {
            flashMessage("Turn on Allow Full Access for QuietKeys in Settings › General › Keyboard › Keyboards to use this.")
            return
        }
        var r: UIResponder? = self
        while let cur = r {
            if let app = cur as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            r = cur.next
        }
        // Fallback: the extension context can open URLs in some hosts (e.g. Today/Messages).
        extensionContext?.open(url, completionHandler: nil)
    }

    private var messageLabel: UILabel?
    private func flashMessage(_ text: String) {
        let l = messageLabel ?? UILabel()
        l.text = text
        l.numberOfLines = 0
        l.font = .systemFont(ofSize: 13)
        l.textAlignment = .center
        l.textColor = keys.theme.keyText
        l.backgroundColor = keys.theme.specialKey
        l.layer.cornerRadius = 8
        l.layer.masksToBounds = true
        l.frame = view.bounds.insetBy(dx: 12, dy: 0).divided(atDistance: 60, from: .minYEdge).slice.offsetBy(dx: 0, dy: 4)
        if messageLabel == nil { view.addSubview(l); messageLabel = l }
        l.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak l] in l?.isHidden = true }
    }

    // MARK: Emoji & clipboard panels

    private var panel: UIView?

    private func closePanel() {
        panel?.removeFromSuperview()
        panel = nil
    }

    private func showEmoji() {
        let p = EmojiPanel(theme: keys.theme)
        p.onEmoji = { [weak self] e in
            guard let self else { return }
            self.engine.clearSwipeState()
            self.engine.type(e, x: nil, y: nil, proxy: self.adapter)
            EmojiPanel.noteRecent(e)
        }
        p.onBackspace = { [weak self] in
            guard let self else { return }
            self.engine.backspace(proxy: self.adapter)
        }
        p.onClose = { [weak self] in self?.closePanel(); self?.refreshCandidates() }
        presentPanel(p)
    }

    private func showClipboard() {
        let p = ClipboardPanel(theme: keys.theme, canReadPasteboard: hasFullAccess)
        p.onPaste = { [weak self] text in
            guard let self else { return }
            self.engine.clearSwipeState()
            self.textDocumentProxy.insertText(text)
            self.engine.resync(self.adapter)
            self.closePanel()
            self.refreshCandidates()
        }
        p.onClose = { [weak self] in self?.closePanel() }
        presentPanel(p)
    }

    private func presentPanel(_ p: UIView) {
        closePanel()
        p.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(p)
        NSLayoutConstraint.activate([
            p.topAnchor.constraint(equalTo: view.topAnchor),
            p.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            p.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            p.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        panel = p
    }
}

/// Available memory for this process in MB (os_proc_available_memory on iOS 13+).
func os_proc_available_memory_mb() -> Int {
    Int(os_proc_available_memory() / 1_048_576)
}
