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
}

/// 候选引擎（按真实输入法的做法）：
/// 把整串字母当成一条格子，词库里每个词的拼音只要能对上其中一段就是一条边
/// （整段全拼 / 只打首字母 / 混着打 / 末尾只打一半都算），再在格子上做 n-best 动态规划：
///   · 整句候选 = 从第一个字母吃到最后一个字母的路径（nihaoma → 你好吗、woyaochifan → 我要吃饭）
///   · 词候选   = 从第一个字母开始能整词吃掉的（没吃完的字母留在输入区继续拼）
/// 这样输入永远有候选，多打一个字母也不会把候选打没。
final class CandidateEngine {

    static let lenBonus = 0.6
    static let joinLog = 8.0
    static let rawScore = 1.6
    static let singlePen = 0.60    // 单字边惩罚，优先出词
    static let sentenceBoost = 0.4 // 整句候选整体靠前
    static let wholeBonus = 0.8    // 一个词就把整串字母吃完（说明就是个词）
    static let singleTailPen = 1.7 // 长句子里挂单字（不 + 证据），比真词矮一头

    private let lexicon: Lexicon
    private let user: UserModel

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
    }

    private struct Query {
        let bytes: [UInt8]
        var count: Int { bytes.count }
    }

    private struct Seg {
        let to: Int
        let mode: Int   // 1 全拼 2 全简拼 3 混打 4 末尾半截
        let partial: Bool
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
                for seg in segs {
                    out.append(Edge(line: Int32(line), to: seg.to,
                                    score: score(freq: freq, wordLen: wlen, mode: seg.mode),
                                    partial: seg.partial))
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
        // pos -> 模式标记位（1 全拼 / 2 简拼 / 4 混打），0 表示还没吃音节
        var cur: [Int: UInt8] = [p: 0]
        var partialSegs: [Seg] = []
        var pos = s
        while pos < keyEnd {
            var sylEnd = pos
            while sylEnd < keyEnd && bytes[sylEnd] != 0x27 { sylEnd += 1 }   // '
            let sylLen = sylEnd - pos
            if sylLen == 0 { return nil }
            let isLast = sylEnd >= keyEnd
            var next: [Int: UInt8] = [:]
            for (p0, mask) in cur {
                // 1) 整个音节打全
                if p0 + sylLen <= n {
                    var ok = true
                    var t = 0
                    while t < sylLen {
                        if bytes[pos + t] != q.bytes[p0 + t] { ok = false; break }
                        t += 1
                    }
                    if ok {
                        let m: UInt8 = (mask == 0 || mask == 1) ? 1 : 4
                        next[p0 + sylLen, default: 0] |= m
                    }
                }
                // 2) 只打首字母
                if p0 < n && bytes[pos] == q.bytes[p0] {
                    let m: UInt8 = (mask == 0 || mask == 2) ? 2 : 4
                    next[p0 + 1, default: 0] |= m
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
            for (p0, mask) in cur where p0 <= n {
                let mode: Int
                switch mask {
                case 1: mode = 1          // 全拼
                case 2: mode = 2          // 全首字母
                case 4: mode = 3          // 混着打
                default: mode = mask == 0 ? 1 : 3
                }
                segs.append(Seg(to: p0, mode: mode, partial: false))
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

    // MARK: - 候选

    func candidates(raw: String, prev: String, limit: Int = 60) -> [Candidate] {
        let letters = CandidateEngine.letters(raw)
        guard !letters.isEmpty else { return [] }
        let q = Query(bytes: Array(letters.utf8))
        let n = q.count

        var cache: [Int: [Edge]] = [:]
        var arr: [Candidate] = []
        var seen = Set<String>()

        // 1) 整句：把整串字母切成若干词吃完的路径
        let sentences = sentencePaths(q, prev: prev, cache: &cache)
        let bestSentence = sentences.first?.score ?? 0
        for s in sentences {
            if seen.contains(s.text) { continue }
            // 跟最优整句差太多的（拼凑出来的长句）就别占坑了
            if s.score < bestSentence - 2.0 { continue }
            seen.insert(s.text)
            arr.append(Candidate(text: s.text, score: s.score + CandidateEngine.sentenceBoost, kind: 0))
            if arr.count >= 5 { break }
        }

        // 2) 词：从第一个字母开始的整词候选（没吃完的字母留在输入区继续拼）
        var heads = edges(from: 0, q: q, cache: &cache)
        heads.sort { $0.score > $1.score }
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
            if e.to < n { sc -= 0.55 * Double(n - e.to) }
            let tail = e.to < n ? String(decoding: q.bytes[e.to...], as: UTF8.self) : ""
            arr.append(Candidate(text: word, score: sc, kind: 0, rest: tail))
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
    }

    /// 字母格子上的 n-best DP：每个位置保留前 K 条走到这里的路径
    private func sentencePaths(_ q: Query, prev: String, cache: inout [Int: [Edge]]) -> [Sentence] {
        let n = q.count
        let keep = 24
        var slots: [Int: [Sentence]] = [0: [Sentence(text: "", score: 0)]]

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
                        if entry.text.isEmpty {
                            sc += user.biBoost(prev: prev, word)
                            if e.to == n { sc += CandidateEngine.wholeBonus }   // 一个词吃完整个输入
                        } else {
                            sc -= CandidateEngine.joinLog
                            if word.count == 1 { sc -= CandidateEngine.singleTailPen }
                        }
                        let text = entry.text + word
                        var bucket = slots[e.to] ?? []
                        if let dup = bucket.firstIndex(where: { $0.text == text }) {
                            if bucket[dup].score < sc {
                                bucket[dup] = Sentence(text: text, score: sc)
                            }
                        } else {
                            bucket.append(Sentence(text: text, score: sc))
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
