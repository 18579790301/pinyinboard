import UIKit

struct KeyDef {
    let id: String
    var title: String
    let units: CGFloat
    let special: Bool
}

/// 单个按键：支持高亮反馈 + 长按连发（退格）
final class KeyButton: UIButton {

    var onTap: (() -> Void)?
    var repeatAction: (() -> Void)?

    private var repeatTimer: Timer?
    private var firedRepeat = false
    /// 平时底色 / 按下底色，按下时整个键明显变色，能看清按到了哪儿
    var normalColor: UIColor? { didSet { applyColor() } }
    var pressedColor: UIColor? { didSet { applyColor() } }

    private func applyColor() {
        backgroundColor = isHighlighted ? (pressedColor ?? normalColor) : normalColor
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.06) { self.applyColor() }
        }
    }

    init() {
        super.init(frame: .zero)
        layer.cornerRadius = Theme.keyCorner
        layer.cornerCurve = .continuous
        layer.masksToBounds = false
        titleLabel?.textAlignment = .center
        addTarget(self, action: #selector(handleDown), for: .touchDown)
        addTarget(self, action: #selector(handleUp), for: [.touchUpInside, .touchDragExit])
        addTarget(self, action: #selector(handleCancel), for: [.touchCancel, .touchUpOutside])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func handleDown() {
        firedRepeat = false
        guard repeatAction != nil else { return }
        repeatTimer?.invalidate()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.firedRepeat = true
            self.repeatAction?()
            self.repeatTimer?.invalidate()
            self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
                self?.repeatAction?()
            }
        }
    }

    @objc private func handleUp() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        if !firedRepeat { onTap?() }
        firedRepeat = false
    }

    @objc private func handleCancel() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        firedRepeat = false
    }
}

protocol KeyboardViewDelegate: AnyObject {
    func keyboardView(_ view: KeyboardView, didTapKey id: String)
}

/// 26 键 QWERTY + 数字符号页
final class KeyboardView: UIView {

    weak var delegate: KeyboardViewDelegate?

    var shiftOn = false { didSet { applyTitles() } }
    var numberMode = false { didSet { rebuild() } }
    var latinMode = false { didSet { applyTitles() } }

    private var rows: [[KeyDef]] = []
    private var buttons: [[KeyButton]] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.background
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - 布局数据

    private var letterRows: [[KeyDef]] {
        var r1: [KeyDef] = []
        for ch in ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"] {
            r1.append(KeyDef(id: ch, title: ch, units: 1, special: false))
        }
        var r2: [KeyDef] = []
        for ch in ["a", "s", "d", "f", "g", "h", "j", "k", "l"] {
            r2.append(KeyDef(id: ch, title: ch, units: 1, special: false))
        }
        var r3: [KeyDef] = [KeyDef(id: "shift", title: "⇧", units: 1.4, special: true)]
        for ch in ["z", "x", "c", "v", "b", "n", "m"] {
            r3.append(KeyDef(id: ch, title: ch, units: 1, special: false))
        }
        r3.append(KeyDef(id: "delete", title: "⌫", units: 1.4, special: true))

        let r4: [KeyDef] = [
            KeyDef(id: "numbers", title: "123", units: 1.2, special: true),
            KeyDef(id: "mode", title: latinMode ? "英" : "中", units: 1.0, special: true),
            KeyDef(id: "comma", title: "，", units: 0.8, special: true),
            KeyDef(id: "space", title: "不正经输入法", units: 4.6, special: false),
            KeyDef(id: "period", title: "。", units: 0.8, special: true),
            KeyDef(id: "return", title: "换行", units: 1.6, special: true)
        ]
        return [r1, r2, r3, r4]
    }

    private var numberRows: [[KeyDef]] {
        var r1: [KeyDef] = []
        for ch in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"] {
            r1.append(KeyDef(id: ch, title: ch, units: 1, special: false))
        }
        var r2: [KeyDef] = []
        for ch in ["@", ".", "-", "_", "/", ":", ";", "(", ")", "￥"] {
            r2.append(KeyDef(id: ch, title: ch, units: 1, special: false))
        }
        var r3: [KeyDef] = []
        for ch in ["#", "+", "*", "=", "%", "&", "\"", "'", "?", "!"] {
            r3.append(KeyDef(id: ch, title: ch, units: 1, special: false))
        }
        let r4: [KeyDef] = [
            KeyDef(id: "letters", title: "ABC", units: 1.2, special: true),
            KeyDef(id: "mode", title: latinMode ? "英" : "中", units: 1.0, special: true),
            KeyDef(id: "comma", title: "，", units: 0.8, special: true),
            KeyDef(id: "space", title: "不正经输入法", units: 4.6, special: false),
            KeyDef(id: "period", title: "。", units: 0.8, special: true),
            KeyDef(id: "return", title: "换行", units: 1.6, special: true)
        ]
        return [r1, r2, r3, r4]
    }

    // MARK: - 构建

    func rebuild() {
        rows = numberMode ? numberRows : letterRows
        for sub in subviews { sub.removeFromSuperview() }
        buttons = []

        for row in rows {
            var line: [KeyButton] = []
            for def in row {
                let b = KeyButton()
                b.setTitle(def.title, for: .normal)
                b.setTitleColor(Theme.keyText, for: .normal)
                b.titleLabel?.font = def.special
                    ? UIFont.systemFont(ofSize: Theme.specialFontSize, weight: .medium)
                    : UIFont.systemFont(ofSize: Theme.letterFontSize, weight: .regular)
                b.normalColor = def.special ? Theme.specialKey : Theme.key
                b.pressedColor = def.special ? Theme.specialKeyPressed : Theme.keyPressed
                b.backgroundColor = b.normalColor
                b.accessibilityIdentifier = def.id
                let keyID = def.id
                b.onTap = { [weak self] in
                    guard let self else { return }
                    self.delegate?.keyboardView(self, didTapKey: keyID)
                }
                if def.id == "delete" {
                    b.repeatAction = { [weak self] in
                        guard let self else { return }
                        self.delegate?.keyboardView(self, didTapKey: "delete")
                    }
                }
                addSubview(b)
                line.append(b)
            }
            buttons.append(line)
        }
        applyTitles()
        setNeedsLayout()
    }

    private func applyTitles() {
        for (ri, row) in rows.enumerated() {
            for (ci, def) in row.enumerated() {
                guard ri < buttons.count, ci < buttons[ri].count else { continue }
                let b = buttons[ri][ci]
                switch def.id {
                case "shift":
                    b.setTitle(shiftOn ? "⇪" : "⇧", for: .normal)
                    b.normalColor = shiftOn ? Theme.key : Theme.specialKey
                    b.pressedColor = shiftOn ? Theme.keyPressed : Theme.specialKeyPressed
                    b.backgroundColor = b.normalColor
                case "mode":
                    b.setTitle(latinMode ? "英" : "中", for: .normal)
                    b.setTitleColor(latinMode ? Theme.accent : Theme.keyText, for: .normal)
                case "space":
                    b.setTitle("不正经输入法", for: .normal)
                    b.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .medium)
                    b.setTitleColor(Theme.accent, for: .normal)
                case "return":
                    b.setTitle("换行", for: .normal)
                    b.titleLabel?.font = UIFont.systemFont(ofSize: 17)
                default:
                    if def.units == 1, def.id.count == 1, def.id.first?.isLetter == true {
                        b.setTitle(shiftOn ? def.title.uppercased() : def.title.lowercased(),
                                   for: .normal)
                    }
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !buttons.isEmpty else { return }
        let rowCount = CGFloat(max(1, rows.count))
        let usable = bounds.height - Theme.topPad - Theme.bottomPad
            - Theme.rowGap * (rowCount - 1)
        let rowH = max(30, usable / rowCount)
        let unit = max(20, (bounds.width - 2 * Theme.sideInset - 9 * Theme.keyGap) / 10)
        for (ri, row) in rows.enumerated() {
            let widths = row.map { $0.units * unit + ($0.units - 1) * Theme.keyGap }
            let rowWidth = widths.reduce(0, +) + CGFloat(max(0, row.count - 1)) * Theme.keyGap
            var x = (bounds.width - rowWidth) / 2
            let y = Theme.topPad + CGFloat(ri) * (rowH + Theme.rowGap)
            for (ci, def) in row.enumerated() {
                guard ri < buttons.count, ci < buttons[ri].count else { continue }
                let w = widths[ci]
                buttons[ri][ci].frame = CGRect(x: x, y: y, width: w, height: rowH)
                x += w + Theme.keyGap
            }
        }
    }
}
