import Foundation

/// 语音转写结果的“清洗器”：去掉语气助词、口吃式重复、反复念叨的同一句话，
/// 保留核心意思，输出简洁可用的文本。纯本地规则，不走网络。
enum SpeechCleaner {

    /// 单字语气词：只在贴着标点或位于句首句尾时删（“好啊”“知道啊”这种有实义的不动）
    private static let singleFillers: Set<Character> = [
        "嗯", "呃", "额", "哦", "噢", "唉", "诶", "哎", "唔", "呀", "哈", "啊"
    ]

    /// 强口头语：出现两次及以上就认定是废话，全删。
    private static let strongFillers: [String] = [
        "你知道吧", "你知道", "怎么说呢", "就是说", "所以说", "然后呢", "那个那个",
        "其实吧", "对不对", "是吧", "好不好", "就这样吧", "那什么", "之类的", "什么的"
    ]

    /// 弱口头语：本身可能有实义（“这个方案”“然后开会”），只在贴着标点、明显是插入语时才删。
    private static let weakFillers: [String] = [
        "那个", "这个", "然后", "就是", "所以", "其实", "反正", "对吧", "这样吧"
    ]

    private static let punctuation: Set<Character> = [
        "，", "。", "！", "？", "、", "；", "：", ",", ".", "!", "?", ";", ":", "…", " "
    ]

    // MARK: - 对外入口

    /// 清洗一段口述文本。
    static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
        s = s.replacingOccurrences(of: "\n", with: "，")
        s = s.replacingOccurrences(of: "\t", with: " ")

        s = collapseLetterRepetition(s)        // 我我我 -> 我
        s = collapsePhraseRepetition(s)        // 就是说就是说 -> 就是说
        s = dropRepeatedClauses(s)             // 我明天去公司。我明天去公司。 -> 只留一句
        s = dropMultiFillers(s)                // 那个 / 然后 / 就是说
        s = dropSingleFillers(s)               // 嗯 / 呃 / 额
        s = tidyPunctuation(s)                 // 清理多余标点与空格
        s = dropRepeatedClauses(s)             // 删词后再去一次重复句
        return s
    }

    // MARK: - 重复

    /// 同一个 1~2 字单元连续出现 3 次以上就压成一次（“我我我”→“我”，“就是就是就是”→“就是”）
    private static func collapseLetterRepetition(_ s: String) -> String {
        var out = ""
        var chars = Array(s)
        var i = 0
        while i < chars.count {
            var matched = false
            // 单元长度 2 重复 2 次即可压（“明天明天”）；单字要 3 次，避免误伤“谢谢/爸爸”
            for unit in [2, 1] {
                let need = unit == 2 ? 2 : 3
                guard i + unit * need <= chars.count else { continue }
                let base = Array(chars[i ..< i + unit])
                var reps = 1
                var j = i + unit
                while j + unit <= chars.count, Array(chars[j ..< j + unit]) == base {
                    reps += 1
                    j += unit
                }
                if reps >= need {
                    out += String(base)
                    i = j
                    matched = true
                    break
                }
            }
            if !matched {
                out.append(chars[i])
                i += 1
            }
        }
        chars = []
        return out
    }

    /// 3~6 字的短语原地重复 2 次以上，压成一次
    private static func collapsePhraseRepetition(_ s: String) -> String {
        let chars = Array(s)
        var out = ""
        var i = 0
        while i < chars.count {
            var matched = false
            for len in stride(from: 6, through: 3, by: -1) {
                guard i + len * 2 <= chars.count else { continue }
                let base = Array(chars[i ..< i + len])
                // 短语里得有实义字符（汉字），避免把标点拿来比较
                guard base.contains(where: { isHan($0) }) else { continue }
                var j = i + len
                var reps = 1
                while j + len <= chars.count, Array(chars[j ..< j + len]) == base {
                    reps += 1
                    j += len
                }
                if reps >= 2 {
                    out += String(base)
                    i = j
                    matched = true
                    break
                }
            }
            if !matched {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    /// “我明天去公司。我明天去公司，然后就这样” 这类整句重复，只保留第一次
    private static func dropRepeatedClauses(_ s: String) -> String {
        let separators = CharacterSet(charactersIn: "。！？!?；;")
        var clauses: [String] = []
        var current = ""
        for ch in s {
            if separators.contains(ch.unicodeScalars.first!) {
                clauses.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        clauses.append(current)

        var seen = Set<String>()
        var kept: [String] = []
        for clause in clauses {
            let key = clause.replacingOccurrences(of: "，", with: "")
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: " ", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty { continue }
            if key.count >= 2, seen.contains(key) { continue }
            if key.count >= 2 { seen.insert(key) }
            kept.append(clause)
        }
        // 段落之间用逗号串起来
        let joined = kept.joined(separator: "，")
        // 再按逗号切一遍，去掉“A，A”这种原地重复的小句
        var parts: [String] = []
        var seen2 = Set<String>()
        for part in joined.components(separatedBy: "，") {
            let key = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.count >= 4, seen2.contains(key) { continue }
            if key.count >= 4 { seen2.insert(key) }
            parts.append(part)
        }
        return parts.joined(separator: "，")
    }

    // MARK: - 口头语

    private static func dropMultiFillers(_ s: String) -> String {
        var out = s
        // 先处理长词，避免“那个那个”被“那个”拆掉后残留
        for filler in strongFillers.sorted(by: { $0.count > $1.count }) {
            let count = out.components(separatedBy: filler).count - 1
            if count == 0 { continue }
            if count >= 2 {
                out = out.replacingOccurrences(of: filler, with: "")
            } else {
                out = removeFillerNextToPunctuation(out, filler: filler)
            }
        }
        for filler in weakFillers.sorted(by: { $0.count > $1.count }) {
            out = removeFillerNextToPunctuation(out, filler: filler, allowStart: false)
        }
        return out
    }

    /// 只删紧挨标点的那个口头语：前一个是标点或句首，或后一个是标点或句尾
    private static func removeFillerNextToPunctuation(_ s: String, filler: String, allowStart: Bool = true) -> String {
        var out = ""
        var rest = Substring(s)
        while let range = rest.range(of: filler) {
            out += rest[rest.startIndex ..< range.lowerBound]
            let before = out.last
            let after = rest[range.upperBound...].first
            let atStart = out.isEmpty
            let beforeIsPunct = before.map { punctuation.contains($0) } ?? true
            let afterIsPunct = after.map { punctuation.contains($0) } ?? true
            let removable = afterIsPunct
                || (allowStart && (atStart || (before != nil && beforeIsPunct)))
            if !removable {
                out += rest[range.lowerBound ..< range.upperBound]
            }
            rest = rest[range.upperBound...]
        }
        out += rest
        return out
    }

    private static func dropSingleFillers(_ s: String) -> String {
        let chars = Array(s)
        var out: [Character] = []
        for (i, ch) in chars.enumerated() {
            guard singleFillers.contains(ch) else {
                out.append(ch)
                continue
            }
            let prev = i > 0 ? chars[i - 1] : nil
            let next = i + 1 < chars.count ? chars[i + 1] : nil
            let prevIsEdge = prev == nil || punctuation.contains(prev!)
            let nextIsEdge = next == nil || punctuation.contains(next!)
            // 句首/句尾/贴着标点的语气词直接删；“好啊”“是啊”这种保留
            if prevIsEdge || nextIsEdge {
                continue
            }
            out.append(ch)
        }
        return String(out)
    }

    // MARK: - 标点

    private static func tidyPunctuation(_ s: String) -> String {
        var out = s
        // 连续标点只留一个
        let rules: [(String, String)] = [
            ("，，", "，"), ("，。", "。"), ("，！", "！"), ("，？", "？"),
            ("。，", "。"), ("！，", "！"), ("？，", "？"), ("、、", "、"),
            ("  ", " ")
        ]
        var changed = true
        while changed {
            changed = false
            for (a, b) in rules where out.contains(a) {
                out = out.replacingOccurrences(of: a, with: b)
                changed = true
            }
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = out.first, punctuation.contains(first), first != " " {
            out.removeFirst()
        }
        while let last = out.last, punctuation.contains(last), last != " " {
            out.removeLast()
        }
        // 空格紧贴标点时去掉
        for p in ["，", "。", "！", "？", "、", "；", "："] {
            out = out.replacingOccurrences(of: " " + p, with: p)
            out = out.replacingOccurrences(of: p + " ", with: p)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isHan(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { (0x4E00 ... 0x9FFF).contains($0.value) }
    }
}
