import UIKit

protocol CandidateBarDelegate: AnyObject {
    func candidateBar(_ bar: CandidateBar, didSelect index: Int)
    func candidateBarDidTapStar(_ bar: CandidateBar)
}

/// 候选栏：左边显示正在输入的拼音，中间横滑候选，右边 ★ 打开常用/片段面板
final class CandidateBar: UIView {

    weak var delegate: CandidateBarDelegate?

    private let composingLabel = UILabel()
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let starButton = UIButton(type: .system)

    private(set) var items: [Candidate] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.barBackground

        composingLabel.font = UIFont.monospacedSystemFont(ofSize: 16, weight: .medium)
        composingLabel.textColor = Theme.accent
        composingLabel.numberOfLines = 1
        composingLabel.lineBreakMode = .byTruncatingHead
        composingLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(composingLabel)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        addSubview(scroll)

        starButton.setTitle("★", for: .normal)
        starButton.titleLabel?.font = UIFont.systemFont(ofSize: 18)
        starButton.setTitleColor(Theme.keyText, for: .normal)
        starButton.translatesAutoresizingMaskIntoConstraints = false
        starButton.addTarget(self, action: #selector(tapStar), for: .touchUpInside)
        addSubview(starButton)

        NSLayoutConstraint.activate([
            composingLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            composingLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            composingLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 96),

            starButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            starButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            starButton.widthAnchor.constraint(equalToConstant: 30),

            scroll.leadingAnchor.constraint(equalTo: composingLabel.trailingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: starButton.leadingAnchor, constant: -2),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.heightAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapStar() {
        delegate?.candidateBarDidTapStar(self)
    }

    func update(composing: String, candidates: [Candidate], prediction: Bool) {
        items = candidates
        composingLabel.text = composing.isEmpty ? (prediction ? "联想" : "") : composing + "｜"
        composingLabel.textColor = composing.isEmpty ? Theme.keyText.withAlphaComponent(0.45) : Theme.accent

        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        for (idx, cand) in candidates.enumerated() {
            let b = UIButton(type: .system)
            let isSnippet = cand.kind == 2
            let isRaw = cand.kind == 3
            b.setTitle(cand.text, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: isRaw ? 17 : 20)
            b.setTitleColor(isSnippet ? Theme.accent : (isRaw ? Theme.keyText.withAlphaComponent(0.55) : Theme.keyText),
                            for: .normal)
            b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
            b.tag = idx
            b.addTarget(self, action: #selector(tapCandidate(_:)), for: .touchUpInside)
            let long = UILongPressGestureRecognizer(target: self, action: #selector(longCandidate(_:)))
            b.addGestureRecognizer(long)
            b.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
            stack.addArrangedSubview(b)
        }
        scroll.setContentOffset(.zero, animated: false)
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
    private func flash(_ message: String) {
        composingLabel.text = message
        composingLabel.textColor = Theme.accent
    }
}
