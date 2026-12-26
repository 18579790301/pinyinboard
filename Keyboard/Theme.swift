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
    /// 按下时的深色反馈，让人一眼看出按的是哪个键
    static let keyPressed = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.62, alpha: 1)
            : UIColor(white: 0.60, alpha: 1)
    }
    static let specialKeyPressed = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.52, alpha: 1)
            : UIColor(white: 0.50, alpha: 1)
    }
    /// 字号：字母 26pt，功能键 17pt，都放大到能看清
    static let letterFontSize: CGFloat = 26
    static let specialFontSize: CGFloat = 17
    static let barHeight: CGFloat = 38
    static let rowHeight: CGFloat = 50
    static let rowGap: CGFloat = 5
    static let keyGap: CGFloat = 6
    static let sideInset: CGFloat = 3
    static let topPad: CGFloat = 5
    static let bottomPad: CGFloat = 5
    static let keyCorner: CGFloat = 8
    /// 总高 = 候选栏 + 4 行按键 + 行间距 + 上下留白（紧凑，别留一堆空地）
    static let keyboardHeight: CGFloat = barHeight + rowHeight * 4 + rowGap * 3 + topPad + bottomPad
}
