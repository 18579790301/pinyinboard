import UIKit

/// 极简键盘：只用来验证「系统到底能不能加载我们的键盘扩展」。
/// 不依赖词库、不建任何索引、不用 Auto Layout、不申请完全访问，
/// 只画一个标签和一排 ABC 键，按下去就把字母打到输入框里。
final class LiteKeyboardViewController: UIInputViewController {

    private let label = UILabel()
    private var keys: [UIButton] = []
    private let letters = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.83, alpha: 1)

        label.text = "LITE ✓"
        label.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        label.textColor = .darkGray
        label.textAlignment = .center
        view.addSubview(label)

        for ch in letters {
            let b = UIButton(type: .system)
            b.setTitle(ch, for: .normal)
            b.setTitleColor(.black, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: 22)
            b.backgroundColor = .white
            b.layer.cornerRadius = 6
            b.addTarget(self, action: #selector(tapKey(_:)), for: .touchUpInside)
            view.addSubview(b)
            keys.append(b)
        }

        let h = view.heightAnchor.constraint(equalToConstant: 132)
        h.priority = UILayoutPriority(999)
        h.isActive = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        label.frame = CGRect(x: 0, y: 4, width: w, height: 18)
        let inset: CGFloat = 4
        let gap: CGFloat = 5
        let cols = 10
        let cellW = (w - inset * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols)
        for (i, b) in keys.enumerated() {
            b.frame = CGRect(x: inset + CGFloat(i) * (cellW + gap), y: 26,
                            width: cellW, height: 96)
        }
    }

    @objc private func tapKey(_ sender: UIButton) {
        guard let t = sender.title(for: .normal) else { return }
        textDocumentProxy.insertText(t)
    }
}
