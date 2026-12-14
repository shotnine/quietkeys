import UIKit
import AVFoundation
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
    /// Every edit goes through the recording proxy so undo/redo can replay it.
    private lazy var raw = ProxyAdapter(textDocumentProxy)
    private let history = EditHistory()
    private lazy var adapter = RecordingProxy(raw, history: history)
    /// The keyboard's own selection (keyboards can't set the app's selection).
    private var selection = VirtualSelection()
    /// selectionDidChange calls caused by our own cursor moves are ignored until this time.
    private var ownMoveUntil: TimeInterval = 0

    // MARK: Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        Shared.registerDefaults()
        keys.delegate = self
        keys.onLayout = { [weak self] in self?.updateSpatialLayout() }
        bar.onPick = { [weak self] i in self?.pickCandidate(i) }
        bar.onTool = { [weak self] t in self?.runTool(t) }
        bar.onSelection = { [weak self] a in self?.selectionAction(a) }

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

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if panel is KeyboardScanPanel { closePanel() }   // never leave the camera running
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
        if Date().timeIntervalSince1970 > ownMoveUntil {
            // The user tapped somewhere in the text: our selection and undo steps no longer line up.
            if selection.active { endSelection() }
            history.breakStep()
        }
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
        case .text, .space, .returnKey: replaceSelectionIfAny()
        case .backspace where selection.active && !selection.isEmpty:
            deleteSelection()
            refreshCandidates()
            return
        default: break
        }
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
            scanBarcode()
            return
        }
        updateShiftForContext()
        refreshCandidates()
    }

    func keysView(_ v: KeysView, typedAlternate text: String) {
        replaceSelectionIfAny()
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
        moveCursor(by)
        if haptics { feedback.impactOccurred(intensity: 0.3) }
    }

    func keysView(_ v: KeysView, moveLine by: Int) {
        for _ in 0..<abs(by) {
            let off = TextNav.lineOffset(before: raw.before ?? "", after: raw.after ?? "", direction: by < 0 ? -1 : 1)
            guard off != 0 else { break }
            moveCursor(off)
        }
        if haptics { feedback.impactOccurred(intensity: 0.4) }
    }

    func keysView(_ v: KeysView, trackpad active: Bool) {
        if haptics { feedback.impactOccurred(intensity: 0.8) }
        if !active { engine.resync(adapter); refreshCandidates() }
    }

    func keysViewToggleSelection(_ v: KeysView) {
        if haptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        if selection.active { if selection.isEmpty { endSelection() } else { showSelection(); selection.active = true; stopExtending = true } }
        else { selection = VirtualSelection(); selection.active = true; stopExtending = false; showSelection() }
    }

    func keysView(_ v: KeysView, shiftSelection began: Bool) {
        if began {
            if selection.active && !selection.isEmpty {
                stopExtending = false          // swipe again: keep growing the same selection
            } else {
                selection = VirtualSelection()
                selection.active = true
                stopExtending = false
            }
            showSelection()
        } else if selection.isEmpty {
            endSelection()
        } else {
            stopExtending = true   // keep it in the bar; the next cursor move clears it
            showSelection()
        }
    }

    /// Moves to the start/end of the text. Apps only show the keyboard the text around the cursor,
    /// often stopping at a line break, so: jump over what's visible, then step one character across
    /// the break and look again. Stop when a step changes nothing (the real start/end).
    private func jumpToTextEdge(forward: Bool, passes: Int, then done: (() -> Void)? = nil) {
        let before = raw.before ?? "", after = raw.after ?? ""
        guard passes < 400 else { finishJump(); done?(); return }
        let visible = forward ? after.count : before.count
        if visible > 0 {
            moveCursorRaw(forward ? visible : -visible)
            history.breakStep()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.jumpToTextEdge(forward: forward, passes: passes + 1, then: done)
            }
            return
        }
        // Nothing visible in that direction: probe one step past a possible line break.
        moveCursorRaw(forward ? 1 : -1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            let b2 = self.raw.before ?? "", a2 = self.raw.after ?? ""
            if b2 == before && a2 == after { self.finishJump(); done?(); return }   // didn't move: at the edge
            self.jumpToTextEdge(forward: forward, passes: passes + 1, then: done)
        }
    }

    private func finishJump() {
        engine.resync(adapter)
        updateShiftForContext()
        refreshCandidates()
    }

    /// After a second tap ends a selection, cursor moves no longer extend it.
    private var stopExtending = false

    /// True while a one-character step past the visible text is being checked.
    private var probePending = false

    /// Moves the cursor, extending the selection if one is being made. Within the visible text the
    /// crossed characters are known; at its edge (usually a line break the app doesn't show us)
    /// it steps one character, then checks what was crossed, or whether it moved at all.
    private func moveCursor(_ by: Int) {
        guard by != 0, !probePending else { return }
        if selection.active, stopExtending { endSelection() }
        let before = raw.before ?? "", after = raw.after ?? ""
        var n = by < 0 ? -min(-by, before.count) : min(by, after.count)
        var crossed = n > 0 ? String(after.prefix(n)) : String(before.suffix(-n))
        let probing = n == 0
        if probing { n = by < 0 ? -1 : 1; crossed = "\n" }
        ownMoveUntil = Date().timeIntervalSince1970 + 0.5
        textDocumentProxy.adjustTextPosition(byCharacterOffset: n)
        history.breakStep()
        if selection.active { selection.moved(by: n, crossed: crossed); showSelection() }
        guard probing else { return }
        probePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.probePending = false
            let b2 = self.raw.before ?? "", a2 = self.raw.after ?? ""
            guard self.selection.active else { return }
            if b2 == before && a2 == after {
                self.selection.revert(by: n)          // didn't move: start/end of the text
            } else if let actual = n > 0 ? b2.last : a2.first, String(actual) != crossed {
                self.selection.revert(by: n)
                self.selection.moved(by: n, crossed: String(actual))
            }
            self.showSelection()
        }
    }

    /// Select All: go to the start, then walk to the end collecting the text on the way.
    private func selectAllTracked() {
        endSelection()
        jumpToTextEdge(forward: false, passes: 0) { [weak self] in
            guard let self else { return }
            self.selection = VirtualSelection()
            self.selection.active = true
            self.stopExtending = false
            self.extendToEnd(passes: 0)
        }
    }

    private func extendToEnd(passes: Int) {
        guard selection.active, passes < 400 else { stopExtending = true; showSelection(); return }
        let offsetBefore = selection.offset
        let visible = (raw.after ?? "").count
        moveCursor(visible > 0 ? visible : 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
            guard let self else { return }
            if visible == 0 && self.selection.offset == offsetBefore {
                self.stopExtending = true          // reached the end
                self.showSelection()
                return
            }
            self.extendToEnd(passes: passes + 1)
        }
    }

    // MARK: Selection & commands

    private func selectedText() -> String {
        if let real = textDocumentProxy.selectedText, !real.isEmpty { return real }
        return selection.text(before: raw.before ?? "", after: raw.after ?? "")
    }

    private func showSelection() {
        bar.selectionText = selection.text(before: raw.before ?? "", after: raw.after ?? "")
    }

    private func endSelection() {
        selection = VirtualSelection()
        stopExtending = false
        bar.selectionText = nil
    }

    private func deleteSelection() {
        if let real = textDocumentProxy.selectedText, !real.isEmpty {
            adapter.deleteBackward()   // apps delete the whole selection on one backspace
        } else {
            selection.delete(adapter) { [weak self] n in self?.moveCursorRaw(n) }
        }
        history.breakStep()
        endSelection()
        engine.resync(adapter)
    }

    private func moveCursorRaw(_ n: Int) {
        ownMoveUntil = Date().timeIntervalSince1970 + 0.5
        textDocumentProxy.adjustTextPosition(byCharacterOffset: n)
    }

    private func replaceSelectionIfAny() {
        if selection.active && !selection.isEmpty { deleteSelection() } else if selection.active { endSelection() }
    }

    private func copyToPasteboard(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        guard hasFullAccess else { flashMessage("Copy and paste need Allow Full Access for QuietKeys."); return false }
        UIPasteboard.general.string = text
        ClipboardHistory.add(text)
        return true
    }

    private func selectionAction(_ a: CandidateBar.SelectionAction) {
        switch a {
        case .copy: if copyToPasteboard(selectedText()) { endSelection(); flashMessage("Copied") }
        case .cut: if copyToPasteboard(selectedText()) { deleteSelection() }
        case .delete: deleteSelection()
        case .cancel: endSelection()
        }
        refreshCandidates()
    }

    func keysView(_ v: KeysView, command: KeyCommand) {
        if haptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        engine.clearSwipeState()
        switch command {
        case .undo:
            endSelection()
            if !history.undo(raw) { flashMessage(history.canUndo ? "Can't undo here: the text changed." : "Nothing to undo") }
        case .redo:
            endSelection()
            if !history.redo(raw) { flashMessage("Nothing to redo") }
        case .copy:
            let t = selectedText()
            if t.isEmpty { flashMessage("Select text first: hold space, then tap with a second finger") }
            else if copyToPasteboard(t) { endSelection(); flashMessage("Copied") }
        case .cut:
            let t = selectedText()
            if t.isEmpty { flashMessage("Select text first: hold space, then tap with a second finger") }
            else if copyToPasteboard(t) { deleteSelection() }
        case .paste:
            guard hasFullAccess else { flashMessage("Paste needs Allow Full Access for QuietKeys."); break }
            guard let t = UIPasteboard.general.string, !t.isEmpty else { flashMessage("Clipboard is empty"); break }
            replaceSelectionIfAny()
            history.breakStep()
            adapter.insert(t)
            history.breakStep()
        case .selectAll:
            selectAllTracked()
        case .selectWord:
            let b = raw.before ?? "", a = raw.after ?? ""
            let w = TextNav.wordAround(before: b, after: a)
            guard w.left + w.right > 0 else { flashMessage("No word at the cursor"); break }
            moveCursorRaw(w.right)
            selection = VirtualSelection()
            selection.active = true
            selection.moved(by: w.left + w.right, crossed: String(b.suffix(w.left)) + String(a.prefix(w.right)))
            stopExtending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.showSelection() }
        case .deleteWord:
            if selection.active && !selection.isEmpty { deleteSelection(); break }
            history.breakStep()
            let n = TextNav.previousWordLength(raw.before ?? "")
            for _ in 0..<n { adapter.deleteBackward() }
            history.breakStep()
        case .lineStart:
            let b = raw.before ?? ""
            let col = b.count - (b.lastIndex(of: "\n").map { b.distance(from: b.startIndex, to: $0) + 1 } ?? 0)
            moveCursor(-col)
        case .textStart, .textEnd:
            endSelection()
            jumpToTextEdge(forward: command == .textEnd, passes: 0)
        case .lineEnd:
            let a = raw.after ?? ""
            moveCursor(a.firstIndex(of: "\n").map { a.distance(from: a.startIndex, to: $0) } ?? a.count)
        }
        engine.resync(adapter)
        updateShiftForContext()
        refreshCandidates()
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
        case .barcode: scanBarcode()
        case .nfc: openApp("scan/nfc")
        case .voice: openApp("dictate")
        case .settings: openApp("settings")
        case .clipboard: showClipboard()
        case .undo: keysView(keys, command: .undo)
        case .redo: keysView(keys, command: .redo)
        }
    }

    /// Scans in the keyboard when the camera works there; otherwise hands off to the app.
    private func scanBarcode() {
        let d = Shared.defaults
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        let statusName = [AVAuthorizationStatus.authorized: "authorized", .denied: "denied", .restricted: "restricted",
                          .notDetermined: "not determined"][status] ?? "unknown"
        func note(_ s: String) { d.set("\(s) (camera permission seen by keyboard: \(statusName))", forKey: Shared.Key.keyboardCameraDiagnostic) }
        guard hasFullAccess, d.bool(forKey: Shared.Key.scanInKeyboard) else { openApp("scan/barcode"); return }
        if d.bool(forKey: Shared.Key.keyboardCameraBlocked) { openApp("scan/barcode"); return }
        // Try unless permission is explicitly refused; the keyboard may see "not determined" even after
        // the app was allowed, and can't show the permission prompt itself.
        guard status != .denied, status != .restricted else {
            note("Not tried: camera permission refused")
            openApp("scan/barcode")
            return
        }
        let p = KeyboardScanPanel(theme: keys.theme)
        p.onCode = { [weak self] code in
            guard let self else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self.closePanel()
            self.replaceSelectionIfAny()
            self.history.breakStep()
            if let b = self.raw.before, let last = b.last, !last.isWhitespace { self.adapter.insert(" ") }
            self.adapter.insert(code)
            if d.bool(forKey: Shared.Key.scanPressesReturn) { self.adapter.insert("\n") }
            self.history.breakStep()
            self.engine.resync(self.adapter)
            self.refreshCandidates()
            note("Works: scanned inside the keyboard")
        }
        p.onUnavailable = { [weak self] why in
            guard let self else { return }
            note("Unavailable: \(why)")
            // Don't make every scan wait 1.5 s for a camera iOS won't give us.
            if !why.contains("in use") && !why.contains("pressure") { d.set(true, forKey: Shared.Key.keyboardCameraBlocked) }
            self.closePanel()
            self.openApp("scan/barcode")
        }
        p.onClose = { [weak self, weak p] in p?.stop(); self?.closePanel() }
        presentPanel(p)
    }

    /// Text the app left for us (a scan or dictation): type it now.
    private func deliverPendingInsert() {
        guard let pending = Shared.takeInsert() else { return }
        engine.resync(adapter)
        history.breakStep()
        if let b = textDocumentProxy.documentContextBeforeInput, let last = b.last, !last.isWhitespace { adapter.insert(" ") }
        adapter.insert(pending.text)
        if pending.pressReturn { adapter.insert("\n") }
        history.breakStep()
        engine.resync(adapter)
    }

    /// Keyboard extensions can't call UIApplication.shared; walk the responder chain to reach it.
    private func openApp(_ path: String) {
        // Tell the app which app to return to (if iOS lets us find out).
        let host = HostApp.detect(from: self)
        var comps = URLComponents(string: "\(Shared.urlScheme)://\(path)")
        var items: [URLQueryItem] = [URLQueryItem(name: "how", value: host.how)]
        if let b = host.bundleID { items.append(URLQueryItem(name: "host", value: b)) }
        if let p = host.pid { items.append(URLQueryItem(name: "pid", value: String(p))) }
        comps?.queryItems = items
        guard let url = comps?.url else { return }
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
        (panel as? KeyboardScanPanel)?.stop()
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
            self.replaceSelectionIfAny()
            self.history.breakStep()
            self.adapter.insert(text)
            self.history.breakStep()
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
