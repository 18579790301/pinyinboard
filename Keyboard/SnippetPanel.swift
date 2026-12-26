import UIKit

protocol SnippetPanelDelegate: AnyObject {
    func snippetPanel(_ panel: SnippetPanel, didSelect text: String)
    func snippetPanelDidTapClose(_ panel: SnippetPanel)
    func snippetPanelDidTapClearLearning(_ panel: SnippetPanel)
    func snippetPanelDidTapImport(_ panel: SnippetPanel)
}

/// 「常用片段」面板：邮箱、电话、地址这类输过一次就一键上屏的内容
final class SnippetPanel: UIView {

    weak var delegate: SnippetPanelDelegate?

    private let titleLabel = UILabel()
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let footer = UILabel()
    private let closeButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let importButton = UIButton(type: .system)
    private var currentTexts: [String] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.background

        titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = Theme.keyText.withAlphaComponent(0.6)
        titleLabel.text = "常用片段 · 点一下直接上屏，长按删除"
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsVerticalScrollIndicator = true
        scroll.addSubview(stack)
        addSubview(scroll)

        footer.font = UIFont.systemFont(ofSize: 12)
        footer.textColor = Theme.keyText.withAlphaComponent(0.45)
        footer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footer)

        configure(closeButton, title: "返回键盘", action: #selector(tapClose))
        configure(clearButton, title: "清空学习", action: #selector(tapClear))
        configure(importButton, title: "从剪贴板导入", action: #selector(tapImport))
        let bar = UIStackView(arrangedSubviews: [closeButton, importButton, clearButton])
        bar.axis = .horizontal
        bar.distribution = .fillEqually
        bar.spacing = 8
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            scroll.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -6),

            stack.topAnchor.constraint(equalTo: scroll.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor),

            footer.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -4),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            bar.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -6),
            bar.heightAnchor.constraint(equalToConstant: 38)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure(_ b: UIButton, title: String, action: Selector) {
        b.setTitle(title, for: .normal)
        b.setTitleColor(Theme.keyText, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 14)
        b.backgroundColor = Theme.specialKey
        b.layer.cornerRadius = 6
        b.addTarget(self, action: action, for: .touchUpInside)
    }

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let v = g.view, v.tag < currentTexts.count else { return }
        UserModel.shared.removeSnippet(currentTexts[v.tag])
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        reload()
    }

    @objc private func tapClose() { delegate?.snippetPanelDidTapClose(self) }
    @objc private func tapClear() { delegate?.snippetPanelDidTapClearLearning(self) }
    @objc private func tapImport() { delegate?.snippetPanelDidTapImport(self) }

    func reload() {
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let model = UserModel.shared
        let list = model.snippets.sorted { $0.count > $1.count }
        let stats = model.stats()
        footer.text = "已学 \(stats.words) 个词 · \(stats.pairs) 条接续 · \(stats.snippets) 个片段"

        if list.isEmpty {
            let empty = UILabel()
            empty.text = "还没有片段。输一次邮箱/电话并回车，就会自动记住。"
            empty.font = UIFont.systemFont(ofSize: 13)
            empty.textColor = Theme.keyText.withAlphaComponent(0.5)
            empty.numberOfLines = 0
            stack.addArrangedSubview(empty)
            return
        }

        currentTexts = list.map { $0.text }
        for (idx, sn) in list.enumerated() {
            let b = UIButton(type: .system)
            b.setTitle(sn.text, for: .normal)
            b.setTitleColor(Theme.accent, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: 15)
            b.titleLabel?.lineBreakMode = .byTruncatingMiddle
            b.contentHorizontalAlignment = .left
            b.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            b.backgroundColor = Theme.key
            b.layer.cornerRadius = 6
            b.heightAnchor.constraint(equalToConstant: 38).isActive = true
            let text = sn.text
            b.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.delegate?.snippetPanel(self, didSelect: text)
            }, for: .touchUpInside)
            b.tag = idx
            let long = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            b.addGestureRecognizer(long)
            stack.addArrangedSubview(b)
        }
    }
}
