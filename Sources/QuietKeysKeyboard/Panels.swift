import UIKit
import KeyCore

/// A full-keyboard overlay with a header (title + close) and content below.
class PanelBase: UIView {
    let theme: KeyTheme
    var onClose: (() -> Void)?
    let content = UIView()

    init(title: String, theme: KeyTheme) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.background.withAlphaComponent(0.98)
        let header = UIStackView()
        header.axis = .horizontal
        header.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = theme.keyText
        let close = UIButton(type: .system)
        close.setTitle("ABC", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        close.tintColor = theme.keyText
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        header.addArrangedSubview(label)
        header.addArrangedSubview(close)
        addSubview(header)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            header.heightAnchor.constraint(equalToConstant: 36),
            content.topAnchor.constraint(equalTo: header.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func closeTapped() { onClose?() }
}

// MARK: Emoji

final class EmojiPanel: PanelBase, UICollectionViewDataSource, UICollectionViewDelegate {
    var onEmoji: ((String) -> Void)?
    var onBackspace: (() -> Void)?

    /// Category name and the code point ranges it draws from.
    static let categories: [(String, String, [ClosedRange<UInt32>])] = [
        ("Recent", "clock", []),
        ("Smileys & People", "face.smiling", [0x1F600...0x1F64F, 0x1F910...0x1F92F, 0x1F970...0x1F97F, 0x1F9D0...0x1F9DF, 0x1F440...0x1F450, 0x1F466...0x1F487, 0x1F90C...0x1F90F, 0x1F918...0x1F91F, 0x1FAE0...0x1FAF8]),
        ("Animals & Nature", "leaf", [0x1F400...0x1F43F, 0x1F330...0x1F344, 0x1F980...0x1F9AF, 0x1FAB0...0x1FABF, 0x1F308...0x1F320]),
        ("Food & Drink", "fork.knife", [0x1F345...0x1F37F, 0x1F950...0x1F96F, 0x1F9C0...0x1F9CF, 0x1FAD0...0x1FADB]),
        ("Activities", "soccerball", [0x1F380...0x1F3CF, 0x1F93A...0x1F94F, 0x1F3D3...0x1F3F0]),
        ("Travel & Places", "car", [0x1F680...0x1F6FF, 0x1F3D4...0x1F3DF, 0x1F5FA...0x1F5FF]),
        ("Objects", "lightbulb", [0x1F4A0...0x1F4FF, 0x1F50A...0x1F53D, 0x1F9E0...0x1F9FF, 0x1FA70...0x1FAAF]),
        ("Symbols", "heart", [0x2600...0x27BF, 0x1F493...0x1F49F, 0x1F300...0x1F307]),
    ]

    private var sections: [[String]] = []
    private var collection: UICollectionView!
    private let tabs = UIStackView()

    static func noteRecent(_ e: String) {
        var r = UserDefaults.standard.stringArray(forKey: "recentEmoji") ?? []
        r.removeAll { $0 == e }
        r.insert(e, at: 0)
        UserDefaults.standard.set(Array(r.prefix(32)), forKey: "recentEmoji")
    }

    init(theme: KeyTheme) {
        super.init(title: "Emoji", theme: theme)
        sections = Self.categories.enumerated().map { i, c in
            if i == 0 { return UserDefaults.standard.stringArray(forKey: "recentEmoji") ?? [] }
            return c.2.flatMap { $0 }.compactMap { v -> String? in
                guard let s = Unicode.Scalar(v), s.properties.isEmojiPresentation else { return nil }
                return String(s)
            }
        }
        let flow = UICollectionViewFlowLayout()
        flow.itemSize = CGSize(width: 40, height: 40)
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 0
        flow.scrollDirection = .horizontal
        flow.headerReferenceSize = .zero
        collection = UICollectionView(frame: .zero, collectionViewLayout: flow)
        collection.backgroundColor = .clear
        collection.dataSource = self
        collection.delegate = self
        collection.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        collection.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(collection)

        tabs.axis = .horizontal
        tabs.distribution = .fillEqually
        tabs.translatesAutoresizingMaskIntoConstraints = false
        for (i, c) in Self.categories.enumerated() {
            let b = UIButton(type: .system)
            b.setImage(UIImage(systemName: c.1), for: .normal)
            b.tintColor = theme.keyText.withAlphaComponent(0.7)
            b.tag = i
            b.accessibilityLabel = c.0
            b.addTarget(self, action: #selector(jump(_:)), for: .touchUpInside)
            tabs.addArrangedSubview(b)
        }
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "delete.left"), for: .normal)
        back.tintColor = theme.keyText
        back.addTarget(self, action: #selector(backspace), for: .touchUpInside)
        tabs.addArrangedSubview(back)
        content.addSubview(tabs)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: content.topAnchor),
            collection.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 4),
            collection.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),
            collection.bottomAnchor.constraint(equalTo: tabs.topAnchor),
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -2),
            tabs.heightAnchor.constraint(equalToConstant: 38),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }
    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { sections[s].count }
    func collectionView(_ c: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let cell = c.dequeueReusableCell(withReuseIdentifier: "e", for: i) as! EmojiCell
        cell.label.text = sections[i.section][i.item]
        return cell
    }
    func collectionView(_ c: UICollectionView, didSelectItemAt i: IndexPath) {
        onEmoji?(sections[i.section][i.item])
    }
    @objc private func jump(_ b: UIButton) {
        guard b.tag < sections.count, !sections[b.tag].isEmpty else { return }
        collection.scrollToItem(at: IndexPath(item: 0, section: b.tag), at: .left, animated: false)
    }
    @objc private func backspace() { onBackspace?() }
}

final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 30)
        label.textAlignment = .center
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: Clipboard

/// Recent clipboard texts (kept in the App Group, newest first, 30 max).
enum ClipboardHistory {
    static func load() -> [String] { Shared.defaults.stringArray(forKey: Shared.Key.clipboard) ?? [] }
    static func add(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 5000 else { return }
        var h = load()
        h.removeAll { $0 == s }
        h.insert(s, at: 0)
        Shared.defaults.set(Array(h.prefix(30)), forKey: Shared.Key.clipboard)
    }
    static func remove(_ s: String) {
        Shared.defaults.set(load().filter { $0 != s }, forKey: Shared.Key.clipboard)
    }
}

final class ClipboardPanel: PanelBase, UITableViewDataSource, UITableViewDelegate {
    var onPaste: ((String) -> Void)?
    private var items: [String] = []
    private let table = UITableView(frame: .zero, style: .plain)

    init(theme: KeyTheme, canReadPasteboard: Bool) {
        super.init(title: "Clipboard", theme: theme)
        if canReadPasteboard, let s = UIPasteboard.general.string { ClipboardHistory.add(s) }
        items = ClipboardHistory.load()
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(table)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: content.topAnchor),
            table.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        if items.isEmpty {
            let l = UILabel()
            l.text = canReadPasteboard ? "Copied text will show up here." : "Allow Full Access to keep a clipboard history."
            l.textColor = theme.keyText.withAlphaComponent(0.6)
            l.textAlignment = .center
            l.numberOfLines = 0
            table.backgroundView = l
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { items.count }
    func tableView(_ t: UITableView, cellForRowAt i: IndexPath) -> UITableViewCell {
        let c = UITableViewCell(style: .default, reuseIdentifier: nil)
        c.backgroundColor = .clear
        c.textLabel?.text = items[i.row].replacingOccurrences(of: "\n", with: " ⏎ ")
        c.textLabel?.textColor = theme.keyText
        c.textLabel?.numberOfLines = 2
        return c
    }
    func tableView(_ t: UITableView, didSelectRowAt i: IndexPath) { onPaste?(items[i.row]) }
    func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt i: IndexPath) -> UISwipeActionsConfiguration? {
        let del = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
            guard let self else { return }
            ClipboardHistory.remove(self.items[i.row])
            self.items.remove(at: i.row)
            t.deleteRows(at: [i], with: .automatic)
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [del])
    }
}
