import Foundation

struct Candidate {
    let text: String
    let score: Double
    let kind: Int      // 0 常规 1 扩展预测 2 片段 3 原始字母
    /// 点这个候选上屏后，还留在输入框里继续拼的字母（nihao w → 上屏「你好」还剩 w）
    let rest: String

    init(text: String, score: Double, kind: Int, rest: String = "") {
        self.text = text
        self.score = score
        self.kind = kind
        self.rest = rest
    }

    /// 把这一串字母全部吃完的候选（词或整句），优先展示给用户
    var full: Bool { rest.isEmpty }
}

/// 候选引擎（按真实输入法的做法）：
/// 把整串字母当成一条格子，词库里每个词的拼音只要能对上其中一段就是一条边
/// （整段全拼 / 只打首字母 / 混着打 / 末尾只打一半都算），再在格子上做 n-best 动态规划：
///   · 整句候选 = 从第一个字母吃到最后一个字母的路径（nihaoma → 你好吗、woyaochifan → 我要吃饭）
///   · 词候选   = 从第一个字母开始能整词吃掉的（没吃完的字母留在输入区继续拼）
/// 这样输入永远有候选，多打一个字母也不会把候选打没。
final class CandidateEngine {

    /// 调试用：在命令行里用环境变量临时调参，不传就用默认值
    private static func knob(_ key: String, _ def: Double) -> Double {
        if let s = ProcessInfo.processInfo.environment[key], let v = Double(s) { return v }
        return def
    }

    static let lenBonus = 0.6
    static let joinLog = knob("PBL_JOINLOG", 6.5)
    static let rawScore = 1.6
    static let singlePen = knob("PBL_SINGLEPEN", 0.60)   // 单字边惩罚，优先出词
    static let sentenceBoost = 0.4 // 整句候选整体靠前
    static let wholeBonus = 0.8    // 一个词就把整串字母吃完（说明就是个词）
    static let singleTailPen = knob("PBL_TAILPEN", 2.5)  // 长句子里挂单字（不 + 证据），比真词矮一头
    static let skipPen = knob("PBL_SKIPPEN", 0.55)       // 每个「少打」的字母扣多少：知乎(zhi'hu) 吃 zhu 少打 2 个 → 扣 1.1
    static let fullPathPen = knob("PBL_FULLPATH", 1.30)  // 剩下的字母本来能一节一节打全时，混打少打的字母再狠扣一档
    static let lmWeight = knob("PBL_LMW", 2.2)
    static let joinDiscount = knob("PBL_JOINDISC", 0.45)  // 两段拼起来本身就是个词时，接缝成本只收这么多
    static let fullCoverBonus = 0.8  // 正好把你的全部字母都吃完的整句，优先      // 「这两个词连在一起像不像人话」的权重
    static let lmUnknown = CharLM.neverScore
    static let lmSentenceFloor = -2.0   // 整句里每个连接点至少要「有人这么说过」，否则整句不要

    private let lexicon: Lexicon
    private let user: UserModel
    private let lm = WordLM.shared
    private let clm = CharLM.shared

    init(lexicon: Lexicon, user: UserModel) {
        self.lexicon = lexicon
        self.user = user
    }

    static func letters(_ raw: String) -> String {
        var out = ""
        for ch in raw.lowercased() where ch.isASCII && ch.isLetter {
            out.append(ch)
        }
        return out
    }

    // MARK: - 边

    private struct Edge {
        let line: Int32
        let to: Int
        let score: Double
        let partial: Bool   // 末尾只打了一半音节
        var firstScalar: UInt32 = 0
        /// 这个词有几个汉字
        var charLen: Int = 0
        /// 匹配方式：1 全拼 2 全简拼 3 混打 4 末尾半截
        var mode: Int = 0
    }

    private struct Query {
        let bytes: [UInt8]
        var count: Int { bytes.count }
    }

    private struct Seg {
        let to: Int
        let mode: Int   // 1 全拼 2 全简拼 3 混打 4 末尾半截
        let partial: Bool
        /// 这条边「少打」了几个字母（音节打全要的字数 − 实际吃掉的字母数）。
        /// zhufengding 里 知乎(zhi'hu) 只吃 zhu 三个字母，少打 2 个 → 要扣分，
        /// 免得它把「筑/珠 + 峰 + 顶」这种老老实实全拼出来的整句挤掉
        var skip: Int = 0
    }

    /// 取一条词条的拼音键范围（到 \t 为止）
    private func keyRange(_ line: Int, _ bytes: [UInt8], _ starts: [Int32]) -> (Int, Int) {
        let s = Int(starts[line])
        let e = line + 1 < starts.count ? Int(starts[line + 1]) : bytes.count
        var keyEnd = s
        while keyEnd < e && bytes[keyEnd] != 0x09 { keyEnd += 1 }
        return (s, keyEnd)
    }

    /// 首个单词节字母 ≥ b 的行号（词库按拼音键排序）
    private func lowerBound(_ b: UInt8, _ bytes: [UInt8], _ starts: [Int32]) -> Int {
        var lo = 0
        var hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if bytes[Int(starts[mid])] < b { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// 输入本身是不是一个「完整音节」（zhu / ni / hao / zhong），
    /// 判断依据：词库里有拼音键正好等于这串字母的词（单音节键没有 ' 号）
    private func isWholeSyllable(_ q: Query) -> Bool {
        guard q.count >= 1, q.count <= 6 else { return false }
        let bytes = lexicon.rawBytes
        let starts = lexicon.rawLineStarts
        var line = lowerBound(q.bytes[0], bytes, starts)
        while line < starts.count {
            let (s, keyEnd) = keyRange(line, bytes, starts)
            if s >= keyEnd { line += 1; continue }
            if bytes[s] > q.bytes[0] { return false }
            if keyEnd - s == q.count {
                var same = true
                var t = 0
                while t < q.count {
                    if bytes[s + t] != q.bytes[t] { same = false; break }
                    t += 1
                }
                if same { return true }
            }
            line += 1
        }
        return false
    }

    /// 打不全的时候：这串字母是某些音节的「开头」（zh、shan、zho），
    /// 把这些音节下的常用字按字频挑出来（zh → 这 只 中 主 张 …），跟系统输入法一个手感
    private func syllablePrefixChars(_ q: Query, cap: Int) -> [String] {
        guard q.count >= 1, q.count <= 5 else { return [] }
        let bytes = lexicon.rawBytes
        let starts = lexicon.rawLineStarts
        var acc: [String: Int32] = [:]
        var line = lowerBound(q.bytes[0], bytes, starts)
        while line < starts.count {
            let (s, keyEnd) = keyRange(line, bytes, starts)
            if s >= keyEnd { line += 1; continue }
            if bytes[s] > q.bytes[0] { break }
            let klen = keyEnd - s
            if klen >= q.count {
                var pure = true
                var t = 0
                while t < klen {
                    if bytes[s + t] == 0x27 { pure = false; break }
                    t += 1
                }
                if pure, lexicon.wordLength(ofLine: line) == 1 {
                    var pref = true
                    var i = 0
                    while i < q.count {
                        if bytes[s + i] != q.bytes[i] { pref = false; break }
                        i += 1
                    }
                    if pref {
                        let w = lexicon.word(ofLine: line)
                        let f = lexicon.freq(ofLine: line)
                        // 一个字可能有好几行（shui/shuo/yue 都是「说」），取最热的那个读音
                        if let old = acc[w], old >= f { } else { acc[w] = f }
                    }
                }
            }
            line += 1
        }
        guard !acc.isEmpty else { return [] }
        return acc.sorted { a, b in
            a.value != b.value ? a.value > b.value : a.key < b.key
        }.prefix(cap).map { $0.key }
    }

    /// 从 p 开始的所有词边
    private func edges(from p: Int, q: Query, cache: inout [Int: [Edge]]) -> [Edge] {
        if let hit = cache[p] { return hit }
        let bytes = lexicon.rawBytes
        let starts = lexicon.rawLineStarts
        let n = q.count
        let first = q.bytes[p]
        var out: [Edge] = []
        var line = lowerBound(first, bytes, starts)
        while line < starts.count {
            let (s, keyEnd) = keyRange(line, bytes, starts)
            if s >= keyEnd { line += 1; continue }
            let head = bytes[s]
            if head > first { break }
            if head == first, let segs = matchSegments(bytes: bytes, s: s, keyEnd: keyEnd, q: q, from: p) {
                let freq = lexicon.freq(ofLine: line)
                let wlen = lexicon.wordLength(ofLine: line)
                let fs = lexicon.firstScalar(ofLine: line)
                for seg in segs {
                    let base = score(freq: freq, wordLen: wlen, mode: seg.mode)
                    var sc = base - CandidateEngine.skipPen * Double(seg.skip)
                    // 这后面一串字母本来可以「一节一节全拼」吃掉（zhu|feng|ding），
                    // 那就别让「知乎(z-hi)」这种中途少打一个字母的读法抢位置
                    if seg.skip > 0, p < fullSplitOK.count, fullSplitOK[p] {
                        sc -= CandidateEngine.fullPathPen * Double(seg.skip)
                    }
                    out.append(Edge(line: Int32(line), to: seg.to,
                                    score: sc,
                                    partial: seg.partial, firstScalar: fs, charLen: wlen,
                                    mode: seg.mode))
                }
            }
            line += 1
        }
        // 每个位置只留分最高的一批边，但「把剩下的字母一次吃完」的长词必须留下，
        // 否则 不正经 这种词会被一堆两字词挤出去
        if out.count > 120 {
            out.sort { $0.score > $1.score }
            var kept = Array(out.prefix(120))
            var longOnes = out.filter { $0.to == n }
            if longOnes.count > 120 { longOnes = Array(longOnes.prefix(120)) }
            kept.append(contentsOf: longOnes)
            var seenEdge = Set<Int>()
            out = kept.filter { e in
                let key = e.to * 100 + Int(e.line % 97)
                let k2 = e.to << 20 | Int(e.line & 0xFFFFF)
                if seenEdge.contains(k2) { return false }
                seenEdge.insert(k2)
                _ = key
                return true
            }
        }
        cache[p] = out
        return out
    }

    /// 按音节推进：每个音节要么整段匹配，要么只吃它的首字母；
    /// 最后一个音节允许只打一半（打不完全也能猜出来）
    private func matchSegments(bytes: [UInt8], s: Int, keyEnd: Int,
                               q: Query, from p: Int) -> [Seg]? {
        let n = q.count
        // pos -> (模式标记位 1 全拼 / 2 简拼 / 4 混打, 已经「少打」了几个字母)
        var cur: [Int: (mask: UInt8, skip: Int)] = [p: (0, 0)]
        var partialSegs: [Seg] = []
        var pos = s
        while pos < keyEnd {
            var sylEnd = pos
            while sylEnd < keyEnd && bytes[sylEnd] != 0x27 { sylEnd += 1 }   // '
            let sylLen = sylEnd - pos
            if sylLen == 0 { return nil }
            let isLast = sylEnd >= keyEnd
            var next: [Int: (mask: UInt8, skip: Int)] = [:]
            for (p0, st) in cur {
                // 1) 整个音节打全
                if p0 + sylLen <= n {
                    var ok = true
                    var t = 0
                    while t < sylLen {
                        if bytes[pos + t] != q.bytes[p0 + t] { ok = false; break }
                        t += 1
                    }
                    if ok {
                        let m: UInt8 = (st.mask == 0 || st.mask == 1) ? 1 : 4
                        let k = p0 + sylLen
                        if let old = next[k] {
                            next[k] = (old.mask | m, min(old.skip, st.skip))
                        } else {
                            next[k] = (m, st.skip)
                        }
                    }
                }
                // 2) 只打首字母。后面还有字母要继续拼，这算「少打」；
                //    正好停在输入结尾的地方打首字母不算（打不全很正常）
                if p0 < n && bytes[pos] == q.bytes[p0] {
                    let m: UInt8 = (st.mask == 0 || st.mask == 2) ? 2 : 4
                    let k = p0 + 1
                    let nsk = st.skip + ((k < n) ? max(0, sylLen - 1) : 0)
                    if let old = next[k] {
                        next[k] = (old.mask | m, min(old.skip, nsk))
                    } else {
                        next[k] = (m, nsk)
                    }
                }
                // 3) 末尾音节只打一半（必须正好停在输入结尾）
                if isLast {
                    let rem = n - p0
                    if rem > 1 && rem < sylLen {
                        var ok = true
                        var t = 0
                        while t < rem {
                            if bytes[pos + t] != q.bytes[p0 + t] { ok = false; break }
                            t += 1
                        }
                        if ok {
                            partialSegs.append(Seg(to: n, mode: 4, partial: true))
                        }
                    }
                }
            }
            if next.isEmpty {
                cur = [:]
                break
            }
            cur = next
            pos = sylEnd + 1
        }
        var segs: [Seg] = []
        if pos >= keyEnd {
            for (p0, st) in cur where p0 <= n {
                let mask = st.mask
                let mode: Int
                switch mask {
                case 1: mode = 1          // 全拼
                case 2: mode = 2          // 全首字母
                case 4: mode = 3          // 混着打
                default: mode = mask == 0 ? 1 : 3
                }
                // 这条边一路走过来，中间有几处是「字母打了一半就跳过去」的
                segs.append(Seg(to: p0, mode: mode, partial: false, skip: st.skip))
            }
        }
        segs.append(contentsOf: partialSegs)
        return segs.isEmpty ? nil : segs
    }

    private func score(freq: Int32, wordLen: Int, mode: Int) -> Double {
        var sc = log10(Double(freq) + 1) + CandidateEngine.lenBonus * Double(max(0, wordLen - 1))
        switch mode {
        case 1: sc += 1.30        // 全拼打完
        case 2: sc += 0.50        // 全简拼
        case 3: sc += 0.85        // 混着打
        default: sc += 0.45       // 末尾半截（它会吃掉剩下的字母，得给点分）
        }
        if wordLen == 1 { sc -= CandidateEngine.singlePen }
        return sc
    }

    /// 两个词接缝处的「像不像人话」分数：
    /// 优先用词对概率，查不到就用「前词末字 → 后词首字」的邻接概率，
    /// 都没有（语料里从没出现）就给一个明确的低分
    private func joinScore(prevScalar: UInt32, prevLine: Int32, prevSingle: Bool,
                           nextScalar: UInt32, nextLine: Int32, nextLen: Int) -> (score: Double, never: Bool) {
        if prevLine >= 0, let w = lm.logProb(prev: prevLine, next: nextLine) {
            return (w, false)
        }
        if prevScalar != 0, nextScalar != 0 {
            if let c = clm.logProb(prev: prevScalar, next: nextScalar) {
                // 接得顺：越顺越接近 0，生僻组合最多扣到 -1.8
                return (max(-1.8, min(0.0, c)), false)
            }
            // 「单个字 + 多字词」是最容易拼错的地方（的|杀人犯、谁|避免）：
            // 语料里查不到就当没这么说过；单字接单字则允许是表被截断了
            if clm.isSaturated(prev: prevScalar) && (prevSingle && nextLen >= 2) == false {
                return (CharLM.neverSoft, false)   // 该字的表被截断过，只能说少见
            }
            if clm.isSaturated(prev: prevScalar) {
                return (CharLM.neverSoft, false)   // 该字的表被截断过，只能说少见
            }
            return (CharLM.neverScore, true)   // 语料里从没这么接过
        }
        return (CharLM.neverScore, false)
    }

    static func lastScalar(of word: String) -> UInt32 {
        word.unicodeScalars.last?.value ?? 0
    }

    // MARK: - 词库里的「拼起来是个真词」证据

    private var compoundCache: [Int64: Bool] = [:]

    /// 「珠峰 + 顶」「峰 + 顶」这种：前一个词的末字和后一个词的首字，本身就是个两字词
    /// （峰顶、你是、是你…）。这是比词频靠谱得多的「该不该连着说」的证据，
    /// 有它就不该按「多切一刀」扣整份接缝成本。
    private func isCompound(_ a: Int32, _ b: Int32) -> Bool {
        if a < 0 || b < 0 { return false }
        let k = Int64(a) << 32 | Int64(UInt32(bitPattern: b))
        if let hit = compoundCache[k] { return hit }
        var ok = false
        let wa = lexicon.word(ofLine: Int(a))
        let wb = lexicon.word(ofLine: Int(b))
        let ka = lexicon.keyText(ofLine: Int(a))
        let kb = lexicon.keyText(ofLine: Int(b))
        if !wa.isEmpty, !wb.isEmpty {
            let lastA = String(wa.suffix(1))
            let firstB = String(wb.prefix(1))
            if let sylA = ka.split(separator: "'").last, let sylB = kb.split(separator: "'").first {
                let key = String(sylA) + "'" + String(sylB)
                let target = lastA + firstB
                if key.utf8.count <= 16 {
                    for e in lexicon.entries(forKey: key) where e.word == target {
                        ok = true
                        break
                    }
                }
            }
        }
        if compoundCache.count > 4096 { compoundCache.removeAll(keepingCapacity: true) }
        compoundCache[k] = ok
        return ok
    }

    // MARK: - 候选

    /// 每个起点 p 往后的字母，能不能正好切成若干个合法音节（不留零头）
    private var fullSplitOK: [Bool] = []

    private func fullySplittable(_ q: Query) -> [Bool] {
        let n = q.count
        var ok = [Bool](repeating: false, count: n + 1)
        ok[n] = true
        let maxLen = max(1, min(6, lexicon.maxSyllableLength))
        var i = n - 1
        while i >= 0 {
            var l = 1
            while l <= maxLen && i + l <= n {
                if ok[i + l] {
                    let s = String(decoding: q.bytes[i..<(i + l)], as: UTF8.self)
                    if lexicon.syllables.contains(s) { ok[i] = true; break }
                }
                l += 1
            }
            i -= 1
        }
        return ok
    }

    func candidates(raw: String, prev: String, limit: Int = 60) -> [Candidate] {
        let letters = CandidateEngine.letters(raw)
        guard !letters.isEmpty else { return [] }
        let q = Query(bytes: Array(letters.utf8))
        let n = q.count

        var cache: [Int: [Edge]] = [:]
        var arr: [Candidate] = []
        var seen = Set<String>()

        // 每个位置往后，这一串字母能不能「一节一节全拼」地吃完（zhu|feng|ding 可以，wdsrf 不行）
        fullSplitOK = fullySplittable(q)

        // 你只打了一个完整音节（zhu、ni、shi）：这时候要的是「这个读音的字」，
        // 按字频排（zhu → 主 住 祝 猪 注 …），而不是拿混打去猜「知乎/账户/只会」
        let oneSyllable = isWholeSyllable(q)

        // 1) 整句：把整串字母切成若干词吃完的路径
        //    只有「每个词之间的接缝在真实语料里出现过」才算人话，否则宁可不出
        let sentences = oneSyllable ? [] : sentencePaths(q, prev: prev, cache: &cache)
        let natural = sentences.filter { $0.badJoins == 0 && ($0.joins == 0 || ($0.lmSum / Double($0.joins)) >= CandidateEngine.lmSentenceFloor) }
        let bestSentence = natural.first?.score ?? 0
        // 同一个开头最多给两句：「我都是如风/如飞/人防/人犯」这种近亲不该把栏位占满
        var prefixCount: [String: Int] = [:]
        var sentenceShown = 0
        for s in natural {
            if seen.contains(s.text) { continue }
            if s.score < bestSentence - 1.5 { continue }
            let key = String(s.text.prefix(2))
            if prefixCount[key, default: 0] >= 2 { continue }
            prefixCount[key, default: 0] += 1
            seen.insert(s.text)
            arr.append(Candidate(text: s.text,
                                 score: s.score + CandidateEngine.sentenceBoost + CandidateEngine.fullCoverBonus,
                                 kind: 0))
            sentenceShown += 1
            if sentenceShown >= 7 { break }
        }

        // 2) 词：从第一个字母开始的整词候选（没吃完的字母留在输入区继续拼）
        var heads = edges(from: 0, q: q, cache: &cache)
        // 一个完整音节只认「全拼对得上」的条目，混打/简拼在这里纯属瞎猜
        if oneSyllable {
            heads = heads.filter { $0.mode == 1 }
        }
        heads.sort { a, b in
            // 一个音节先出单字（zhu → 住 猪 主 祝），再出「西安」这种正好同音的整词
            if oneSyllable, (a.charLen == 1) != (b.charLen == 1) { return a.charLen == 1 }
            return a.score > b.score
        }
        var tailCount = 0
        for e in heads {
            if arr.count >= limit { break }
            let word = lexicon.word(ofLine: Int(e.line))
            if word.isEmpty { continue }
            if seen.contains(word) { continue }
            if e.to < n {
                if tailCount >= 12 { continue }
                tailCount += 1
            }
            seen.insert(word)
            var sc = e.score + user.uniBoost(word) + user.biBoost(prev: prev, word)
            // 吃掉的字母越多越可靠
            if e.to < n { sc -= 0.80 * Double(n - e.to) }
            let tail = e.to < n ? String(decoding: q.bytes[e.to...], as: UTF8.self) : ""
            arr.append(Candidate(text: word, score: sc, kind: 0, rest: tail))
        }

        // 2.5) 排序：先排「把整串字母吃完」的（词或整句），再按分数；没吃完的放后面
        arr.sort { a, b in
            if a.full != b.full { return a.full && !b.full }
            return a.score > b.score
        }

        // 2.6) 打不全（zh / sh 只打一半）：把「这些音节下的常用字」放最前面，
        //      像系统输入法一样先出字，别让「之后/最后」这种猜出来的词占住第一位
        if !oneSyllable || q.count == 1 {
            let prefChars = syllablePrefixChars(q, cap: 10)
            if !prefChars.isEmpty {
                var lead: [Candidate] = []
                var leadSeen = Set<String>()
                for w in prefChars where !leadSeen.contains(w) {
                    leadSeen.insert(w)
                    lead.append(Candidate(text: w, score: 0, kind: 0))
                }
                if !lead.isEmpty {
                    lead.append(contentsOf: arr.filter { !leadSeen.contains($0.text) })
                    arr = lead
                }
            }
        }

        // 3) 片段记忆（邮箱 / 电话 / 地址）压在最前
        let snippets = user.matchedSnippets(for: letters)
        if !snippets.isEmpty {
            var head = snippets.map { Candidate(text: $0.0.text, score: $0.1, kind: 2) }
            head.append(contentsOf: arr.filter { c in !head.contains(where: { $0.text == c.text }) })
            arr = head
        }

        // 4) 原始字母（英文/账号直接上屏）永远放最后
        if !seen.contains(letters) {
            arr.append(Candidate(text: letters, score: CandidateEngine.rawScore, kind: 3))
        }
        return Array(arr.prefix(limit))
    }

    private struct Sentence {
        let text: String
        let score: Double
        /// 这句话最后一个词的行号，用来查「下一个词接得顺不顺」
        let last: Int32
        /// 各连接点的语言模型分数累计 + 连接点个数（判断这话像不像人话）
        let lmSum: Double
        let joins: Int
        /// 有几处接缝是「语料里从没这么说过」
        let badJoins: Int
        /// 这句话最后一个字（标量），查接缝用
        let lastScalar: UInt32
        /// 最后一个词有几个汉字
        let lastCharLen: Int
    }

    /// 字母格子上的 n-best DP：每个位置保留前 K 条走到这里的路径
    private func sentencePaths(_ q: Query, prev: String, cache: inout [Int: [Edge]]) -> [Sentence] {
        let n = q.count
        let keep = 24
        var slots: [Int: [Sentence]] = [0: [Sentence(text: "", score: 0, last: -1, lmSum: 0, joins: 0, badJoins: 0, lastScalar: 0, lastCharLen: 1)]]

        var pos = 0
        while pos < n {
            if let entries = slots[pos] {
                var es = edges(from: pos, q: q, cache: &cache)
                if es.count > 40 {
                    es.sort { $0.score > $1.score }
                    es = Array(es.prefix(40))
                }
                for entry in entries {
                    let used = entry.text.count
                    if used >= 8 { continue }
                    for e in es {
                        if e.to <= pos { continue }
                        let word = lexicon.word(ofLine: Int(e.line))
                        if word.isEmpty { continue }
                        var sc = entry.score + e.score + user.uniBoost(word)
                        var lmSum = entry.lmSum
                        var joins = entry.joins
                        var badJoins = entry.badJoins
                        let lastScalar = CandidateEngine.lastScalar(of: word)
                        if entry.text.isEmpty {
                            sc += user.biBoost(prev: prev, word)
                            if e.to == n { sc += CandidateEngine.wholeBonus }   // 一个词吃完整个输入
                        } else {
                            // 只有「前一个词 + 结尾一个字」拼起来本身就是个词（珠峰+顶 = 峰顶）才算自然，
                            // 两边都是词的不打折，否则 玩上|齿什么、不真|格局 这种也会被放行
                            let joined = word.count == 1 && entry.lastCharLen >= 2 && e.to == n
                                && isCompound(Int32(entry.last), e.line)
                            sc -= joined ? CandidateEngine.joinLog * CandidateEngine.joinDiscount
                                        : CandidateEngine.joinLog
                            if word.count == 1 { sc -= CandidateEngine.singleTailPen }
                            // 语言模型：前一个词后面接这个词，人话里常不常见
                            let js = joinScore(prevScalar: entry.lastScalar, prevLine: entry.last,
                                               prevSingle: entry.lastCharLen <= 1,
                                               nextScalar: e.firstScalar, nextLine: e.line,
                                               nextLen: e.charLen)
                            sc += CandidateEngine.lmWeight * js.score
                            lmSum = entry.lmSum + js.score
                            joins = entry.joins + 1
                            if js.never { badJoins = entry.badJoins + 1 }
                        }
                        let text = entry.text + word
                        var bucket = slots[e.to] ?? []
                        if let dup = bucket.firstIndex(where: { $0.text == text }) {
                            if bucket[dup].score < sc {
                                bucket[dup] = Sentence(text: text, score: sc, last: e.line,
                                                       lmSum: lmSum, joins: joins, badJoins: badJoins,
                                                       lastScalar: lastScalar, lastCharLen: e.charLen)
                            }
                        } else {
                            bucket.append(Sentence(text: text, score: sc, last: e.line,
                                                   lmSum: lmSum, joins: joins, badJoins: badJoins,
                                                   lastScalar: lastScalar, lastCharLen: e.charLen))
                        }
                        if bucket.count > keep {
                            bucket = Array(bucket.sorted { $0.score > $1.score }.prefix(keep))
                        }
                        slots[e.to] = bucket
                    }
                }
            }
            pos += 1
        }

        guard let finals = slots[n] else { return [] }
        var out = finals.sorted { $0.score > $1.score }
        // 单个字的「整句」交给词候选
        out = out.filter { $0.text.count > 1 || n <= 2 }
        return Array(out.prefix(6))
    }

    // MARK: - 联想

    func nextWords(after word: String) -> [String] {
        user.nextWords(after: word)
    }
}
