import UIKit

enum Theme {
    static let background = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.12, alpha: 1)
            : UIColor(white: 0.82, alpha: 1)
    }
    static let key = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.32, alpha: 1)
            : UIColor.white
    }
    static let specialKey = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.24, alpha: 1)
            : UIColor(white: 0.66, alpha: 1)
    }
    static let keyText = UIColor { trait in
        trait.userInterfaceStyle == .dark ? .white : .black
    }
    static let accent = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.36, green: 0.62, blue: 1.0, alpha: 1)
            : UIColor(red: 0.05, green: 0.42, blue: 0.94, alpha: 1)
    }
    static let barBackground = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.18, alpha: 1)
            : UIColor(white: 0.95, alpha: 1)
    }
    /// 总高：候选栏 + 4 行按键 + 间距，接近系统键盘的紧凑度
    static let keyboardHeight: CGFloat = 258
    static let barHeight: CGFloat = 40
    static let rowHeight: CGFloat = 46
    static let rowGap: CGFloat = 5
    static let keyGap: CGFloat = 6
    static let sideInset: CGFloat = 3
    static let topPad: CGFloat = 6
    static let bottomPad: CGFloat = 6
}
