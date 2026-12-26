import UIKit

protocol CandidateBarDelegate: AnyObject {
    func candidateBar(_ bar: CandidateBar, didSelect index: Int)
    func candidateBarDidTapStar(_ bar: CandidateBar)
    func candidateBarDidTapSymbol(_ bar: CandidateBar)
}

/// 候选栏：左边显示正在输入的拼音，中间横滑候选，右边 ★ 打开常用/片段面板
///
/// 注意：这里**全部手工布局**，不用 Auto Layout / UIStackView。
/// 之前用 scrollView + stackView 互相约束，候选一多就会解不出约束、
/// 每帧反复重排，主线程被拖死，系统会判定键盘无响应并杀掉扩展。
final class CandidateBar: UIView {

    weak var delegate: CandidateBarDelegate?

    private let composingLabel = UILabel()
    private let scroll = UIScrollView()
    private let starButton = UIButton(type: .system)
    private let symbolButton = UIButton(type: .system)
    private var buttons: [UIButton] = []

    private(set) var items: [Candidate] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.barBackground

        composingLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        composingLabel.textColor = Theme.accent
        composingLabel.numberOfLines = 1
        composingLabel.lineBreakMode = .byTruncatingHead
        addSubview(composingLabel)

        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.backgroundColor = .clear
        addSubview(scroll)

        starButton.setTitle("★", for: .normal)
        starButton.titleLabel?.font = UIFont.systemFont(ofSize: 20)
        starButton.setTitleColor(Theme.keyText, for: .normal)
        starButton.addTarget(self, action: #selector(tapStar), for: .touchUpInside)
        addSubview(starButton)

        symbolButton.setTitle("符", for: .normal)
        symbolButton.titleLabel?.font = UIFont.systemFont(ofSize: 18, weight: .medium)
        symbolButton.setTitleColor(Theme.accent, for: .normal)
        symbolButton.addTarget(self, action: #selector(tapSymbol), for: .touchUpInside)
        addSubview(symbolButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapStar() {
        delegate?.candidateBarDidTapStar(self)
    }

    @objc private func tapSymbol() {
        delegate?.candidateBarDidTapSymbol(self)
    }

    func update(composing: String, candidates: [Candidate], prediction: Bool) {
        items = candidates
        // 候选栏不再显示正在打的拼音字母（占地方又没信息量），只保留临时提示
        composingLabel.text = ""

        for b in buttons { b.removeFromSuperview() }
        buttons.removeAll(keepingCapacity: true)

        for (idx, cand) in candidates.enumerated() {
            let b = UIButton(type: .system)
            let isSnippet = cand.kind == 2
            let isRaw = cand.kind == 3
            b.setTitle(cand.text, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: isRaw ? 17 : 21)
            b.setTitleColor(isSnippet ? Theme.accent
                                      : (isRaw ? Theme.keyText.withAlphaComponent(0.55) : Theme.keyText),
                            for: .normal)
            // 单字候选收窄一点：一屏能多放两三个字（打 zhu 要能看到「祝」）
            b.contentEdgeInsets = UIEdgeInsets(top: 0, left: cand.text.count == 1 ? 5 : 8,
                                               bottom: 0, right: cand.text.count == 1 ? 5 : 8)
            b.tag = idx
            b.addTarget(self, action: #selector(tapCandidate(_:)), for: .touchUpInside)
            b.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(longCandidate(_:))))
            scroll.addSubview(b)
            buttons.append(b)
        }
        scroll.setContentOffset(.zero, animated: false)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        guard h > 0, bounds.width > 0 else { return }

        let starW: CGFloat = 28
        starButton.frame = CGRect(x: bounds.width - starW - 4, y: 0, width: starW, height: h)
        let symW: CGFloat = 28
        symbolButton.frame = CGRect(x: starButton.frame.minX - symW, y: 0, width: symW, height: h)

        let text = composingLabel.text ?? ""
        var labelW: CGFloat = 0
        if !text.isEmpty {
            let raw = (text as NSString).size(withAttributes: [.font: composingLabel.font as Any]).width
            labelW = max(18, min(96, raw + 4))
        }
        composingLabel.frame = CGRect(x: 8, y: 0, width: labelW, height: h)

        let scrollX = 8 + labelW + (labelW > 0 ? 6 : 0)
        let scrollW = max(20, symbolButton.frame.minX - 2 - scrollX)
        scroll.frame = CGRect(x: scrollX, y: 0, width: scrollW, height: h)

        var x: CGFloat = 0
        for b in buttons {
            var w = b.sizeThatFits(CGSize(width: 600, height: h)).width
            if w.isNaN || w <= 1 { w = 46 }
            w = min(w, scrollW)
            b.frame = CGRect(x: x, y: 0, width: w, height: h)
            x += w + 2
        }
        scroll.contentSize = CGSize(width: max(x, 1), height: h)
    }

    @objc private func tapCandidate(_ sender: UIButton) {
        delegate?.candidateBar(self, didSelect: sender.tag)
    }

    @objc private func longCandidate(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let b = g.view as? UIButton, b.tag < items.count else { return }
        let text = items[b.tag].text
        guard text.count >= 3 else { return }
        UserModel.shared.addSnippet(text, weight: 3)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        flash("已存常用 ✓")
    }

    /// 临时提示（下一次 update 会被覆盖）
    func flash(_ message: String) {
        composingLabel.text = message
        composingLabel.textColor = Theme.accent
        setNeedsLayout()
    }
}
