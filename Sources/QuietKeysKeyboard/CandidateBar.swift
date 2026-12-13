import UIKit
import KeyCore

/// The strip above the keys: three candidates while typing, otherwise a toolbar
/// (scan barcode, scan NFC, dictate, clipboard, settings).
final class CandidateBar: UIView {
    enum Tool: Int, CaseIterable { case barcode, nfc, voice, clipboard, settings }

    var onPick: ((Int) -> Void)?
    var onTool: ((Tool) -> Void)?
    var theme = KeyTheme.current(dark: false) { didSet { apply() } }

    private let candidateStack = UIStackView()
    private let toolStack = UIStackView()
    private var candidateButtons: [UIButton] = []
    private var separators: [UIView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        for stack in [candidateStack, toolStack] {
            stack.axis = .horizontal
            stack.distribution = .fillEqually
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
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
            (.barcode, "barcode.viewfinder", "Scan barcode"), (.nfc, "wave.3.right", "Scan NFC tag"),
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

    func show(_ c: Candidates) {
        current = c
        let hasWords = !c.words.isEmpty
        candidateStack.isHidden = !hasWords
        separators.forEach { $0.isHidden = !hasWords }
        toolStack.isHidden = hasWords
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
        separators.forEach { $0.backgroundColor = theme.keyText.withAlphaComponent(0.25) }
    }

    @objc private func picked(_ b: UIButton) {
        if let idx = slotIndex(b.tag, count: current.words.count) { onPick?(idx) }
    }
    @objc private func tool(_ b: UIButton) {
        if let t = Tool(rawValue: b.tag) { onTool?(t) }
    }
}
