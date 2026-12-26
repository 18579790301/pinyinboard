import UIKit

protocol SymbolPanelDelegate: AnyObject {
    func symbolPanel(_ panel: SymbolPanel, didTap symbol: String)
    func symbolPanelDidTapClose(_ panel: SymbolPanel)
}

/// 标点面板：点候选栏「符」打开，一屏放全中文标点 + 常用符号，点一下直接上屏、不收起，
/// 可以连着点好几个。纯手工布局，不用 Auto Layout（横滑/网格区域用约束最容易拖死主线程）。
final class SymbolPanel: UIView {

    weak var delegate: SymbolPanelDelegate?

    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private var buttons: [UIButton] = []
    private let cols = 7

    /// 中文标点在前（最常用），半角符号在后
    private let symbols: [String] = [
        "，", "。", "？", "！", "、", "：", "；",
        "“", "”", "‘", "’", "（", "）", "《",
        "》", "【", "】", "…", "—", "·", "～",
        "￥", "¥", "@", "#", "%", "&", "*",
        "+", "-", "=", "/", "\\", "|", "°"
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.background

        titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = Theme.keyText.withAlphaComponent(0.6)
        titleLabel.text = "标点符号 · 点一下就上屏"
        addSubview(titleLabel)

        closeButton.setTitle("返回键盘", for: .normal)
        closeButton.setTitleColor(Theme.keyText, for: .normal)
        closeButton.titleLabel?.font = UIFont.systemFont(ofSize: 14)
        closeButton.backgroundColor = Theme.specialKey
        closeButton.layer.cornerRadius = 6
        closeButton.addTarget(self, action: #selector(tapClose), for: .touchUpInside)
        addSubview(closeButton)

        for s in symbols {
            let b = UIButton(type: .system)
            b.setTitle(s, for: .normal)
            b.setTitleColor(Theme.keyText, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: 24)
            b.backgroundColor = Theme.key
            b.layer.cornerRadius = 5
            b.addTarget(self, action: #selector(tapSymbol(_:)), for: .touchUpInside)
            addSubview(b)
            buttons.append(b)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapClose() { delegate?.symbolPanelDidTapClose(self) }

    @objc private func tapSymbol(_ sender: UIButton) {
        let title = sender.title(for: .normal) ?? ""
        guard !title.isEmpty else { return }
        UIDevice.current.playInputClick()
        sender.alpha = 0.35
        UIView.animate(withDuration: 0.15) { sender.alpha = 1 }
        delegate?.symbolPanel(self, didTap: title)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        titleLabel.frame = CGRect(x: 12, y: 8, width: w - 24, height: 18)

        let closeH: CGFloat = 32
        closeButton.frame = CGRect(x: 12, y: h - closeH - 8, width: w - 24, height: closeH)

        let gap: CGFloat = 5
        let side: CGFloat = 8
        let gridTop: CGFloat = 32
        let gridBottom = closeButton.frame.minY - 8
        let rows = max(1, Int(ceil(Double(buttons.count) / Double(cols))))
        let cellW = (w - side * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let cellH = max(24, (gridBottom - gridTop - gap * CGFloat(rows - 1)) / CGFloat(rows))

        for (i, b) in buttons.enumerated() {
            let r = i / cols
            let c = i % cols
            b.frame = CGRect(x: side + CGFloat(c) * (cellW + gap),
                             y: gridTop + CGFloat(r) * (cellH + gap),
                             width: cellW, height: cellH)
        }
    }
}
