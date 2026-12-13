import UIKit
import KeyCore

/// The strip above the keys: three candidates while typing, otherwise a toolbar
/// (scan barcode, scan NFC, dictate, clipboard, settings).
final class CandidateBar: UIView {
    enum Tool: Int, CaseIterable { case barcode, nfc, voice, clipboard, settings, undo, redo }
    enum SelectionAction: Int { case copy, cut, delete, cancel }

    var onPick: ((Int) -> Void)?
    var onTool: ((Tool) -> Void)?
    var onSelection: ((SelectionAction) -> Void)?
    var theme = KeyTheme.current(dark: false) { didSet { apply() } }

    private let candidateStack = UIStackView()
    private let toolStack = UIStackView()
    /// Barcode and NFC buttons, always visible at the left.
    private let scanStack = UIStackView()
    private let selectionStack = UIStackView()
    private let selectionLabel = UILabel()
    private var candidateButtons: [UIButton] = []
    private var separators: [UIView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        scanStack.axis = .horizontal
        scanStack.distribution = .fillEqually
        scanStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scanStack)
        NSLayoutConstraint.activate([
            scanStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            scanStack.topAnchor.constraint(equalTo: topAnchor),
            scanStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            scanStack.widthAnchor.constraint(equalToConstant: 84),
        ])
        for (tool, symbol, label) in [(Tool.barcode, "barcode.viewfinder", "Scan barcode"), (Tool.nfc, "wave.3.right", "Scan NFC tag")] {
            let b = UIButton(type: .system)
            b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)), for: .normal)
            b.accessibilityLabel = label
            b.tag = tool.rawValue
            b.addTarget(self, action: #selector(tool(_:)), for: .touchUpInside)
            scanStack.addArrangedSubview(b)
        }
        for stack in [candidateStack, toolStack, selectionStack] {
            stack.axis = .horizontal
            stack.distribution = stack === selectionStack ? .fill : .fillEqually
            stack.spacing = stack === selectionStack ? 4 : 0
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: scanStack.trailingAnchor, constant: 2),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        selectionLabel.font = .systemFont(ofSize: 14)
        selectionLabel.lineBreakMode = .byTruncatingMiddle
        selectionLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        selectionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        selectionStack.addArrangedSubview(selectionLabel)
        for (action, title) in [(SelectionAction.copy, "Copy"), (.cut, "Cut"), (.delete, "Delete"), (.cancel, "✕")] {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            b.tag = action.rawValue
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.addTarget(self, action: #selector(selectionTapped(_:)), for: .touchUpInside)
            selectionStack.addArrangedSubview(b)
        }
        selectionStack.isHidden = true
        for i in 0..<3 {
            let b = UIButton(type: .system)
            b.titleLabel?.font = .systemFont(ofSize: 17)
            b.titleLabel?.lineBreakMode = .byTruncatingMiddle
            b.tag = i
            b.addTarget(self, action: #selector(picked(_:)), for: .touchUpInside)
            candidateStack.addArrangedSubview(b)
            candidateButtons.append(b)
        }
        for i in 1..<3 {
            let s = UIView()
            s.isUserInteractionEnabled = false
            s.translatesAutoresizingMaskIntoConstraints = false
            addSubview(s)
            separators.append(s)
            NSLayoutConstraint.activate([
                s.widthAnchor.constraint(equalToConstant: 1),
                s.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.5),
                s.centerYAnchor.constraint(equalTo: centerYAnchor),
                NSLayoutConstraint(item: s, attribute: .centerX, relatedBy: .equal, toItem: candidateStack,
                                   attribute: .trailing, multiplier: CGFloat(i) / 3, constant: 0),
            ])
        }
        let symbols: [(Tool, String, String)] = [
            (.undo, "arrow.uturn.backward", "Undo"), (.redo, "arrow.uturn.forward", "Redo"),
            (.voice, "mic", "Dictate"), (.clipboard, "doc.on.clipboard", "Clipboard"), (.settings, "gearshape", "Settings"),
        ]
        for (tool, symbol, label) in symbols {
            let b = UIButton(type: .system)
            b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)), for: .normal)
            b.accessibilityLabel = label
            b.tag = tool.rawValue
            b.addTarget(self, action: #selector(tool(_:)), for: .touchUpInside)
            toolStack.addArrangedSubview(b)
        }
        show(Candidates())
    }
    required init?(coder: NSCoder) { fatalError() }

    private var current = Candidates()
    /// Text of the keyboard's own selection; while set, the bar shows it with Copy/Cut/Delete.
    var selectionText: String? {
        didSet { show(current) }
    }

    func show(_ c: Candidates) {
        current = c
        let selecting = selectionText != nil
        let hasWords = !c.words.isEmpty && !selecting
        selectionStack.isHidden = !selecting
        if let t = selectionText { selectionLabel.text = t.isEmpty ? "Selecting… move the cursor" : "“\(t.replacingOccurrences(of: "\n", with: " "))”" }
        candidateStack.isHidden = !hasWords
        separators.forEach { $0.isHidden = !hasWords }
        toolStack.isHidden = hasWords || selecting
        // Middle slot holds the best guess, as on the system keyboard: order [2nd, best, 3rd].
        for (i, b) in candidateButtons.enumerated() {
            let idx = slotIndex(i, count: c.words.count)
            if let idx, idx < c.words.count {
                var title = c.words[idx]
                if !c.isPrediction, idx == 0, c.words.count > 1, c.autocorrectIndex != nil { title = "“\(title)”" }
                b.setTitle(title, for: .normal)
                b.isEnabled = true
                b.titleLabel?.font = .systemFont(ofSize: 17, weight: idx == c.autocorrectIndex ? .semibold : .regular)
            } else {
                b.setTitle("", for: .normal)
                b.isEnabled = false
            }
        }
        apply()
    }

    /// Which candidate index sits in visual slot i (0 left, 1 middle, 2 right).
    private func slotIndex(_ slot: Int, count: Int) -> Int? {
        if count == 0 { return nil }
        if current.isPrediction || current.autocorrectIndex == nil {
            // Typed word left, others after it.
            return slot
        }
        // With an autocorrection pending: typed word left, correction middle, alternative right.
        let a = current.autocorrectIndex!
        let others = (0..<count).filter { $0 != 0 && $0 != a }
        switch slot {
        case 0: return 0
        case 1: return a
        default: return others.first
        }
    }

    private func apply() {
        backgroundColor = .clear
        for b in candidateButtons { b.setTitleColor(theme.keyText, for: .normal) }
        for b in toolStack.arrangedSubviews { (b as? UIButton)?.tintColor = theme.keyText.withAlphaComponent(0.8) }
        for b in scanStack.arrangedSubviews { (b as? UIButton)?.tintColor = theme.accent }
        selectionLabel.textColor = theme.keyText
        for b in selectionStack.arrangedSubviews { (b as? UIButton)?.tintColor = theme.accent }
        separators.forEach { $0.backgroundColor = theme.keyText.withAlphaComponent(0.25) }
    }

    @objc private func picked(_ b: UIButton) {
        if let idx = slotIndex(b.tag, count: current.words.count) { onPick?(idx) }
    }
    @objc private func selectionTapped(_ b: UIButton) {
        if let a = SelectionAction(rawValue: b.tag) { onSelection?(a) }
    }
    @objc private func tool(_ b: UIButton) {
        if let t = Tool(rawValue: b.tag) { onTool?(t) }
    }
}
