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

/// 候选引擎：音节切分 → 词级 DAG → n-best 组合，再叠加学习权重与片段记忆
final class CandidateEngine {

    static let lenBonus = 0.6
    static let joinLog = 7.0
    static let extPenalty = 2.5
    static let rawScore = 1.6
    static let restPenalty = 3.0      // 后面还多打了字母（nihao w），基本只留「词+尾巴」那一个
    static let predictPenalty = 1.25  // 少打的音节（w → 我们），按缺几个音节扣分
    static let abbrPenalty = 0.75     // 简拼补出来的音节扣分
    static let abbrJoin = 4.5         // 简拼多词拼接惩罚
    static let abbrSinglePen = 3.0    // 简拼里单字词额外惩罚
    static let abbrFullBonus = 2.5    // 整个输入正好是一个词

    private let lexicon: Lexicon
    private let segmenter: Segmenter
    private let user: UserModel

    private struct Edge {
        let end: Int
        let word: String
        let freq: Int32
    }

    private struct AbbrEdge {
        let end: Int
        let word: String
        let freq: Int32
        let ext: Double
    }

    init(lexicon: Lexicon, user: UserModel) {
        self.lexicon = lexicon
        self.segmenter = Segmenter(lexicon: lexicon)
        self.user = user
    }

    static func letters(_ raw: String) -> String {
        var out = ""
        for ch in raw.lowercased() where ch.isASCII && ch.isLetter {
            out.append(ch)
        }
        return out
    }

    // MARK: - 候选

    func candidates(raw: String, prev: String, limit: Int = 60) -> [Candidate] {
        let letters = CandidateEngine.letters(raw)
        guard !letters.isEmpty else { return [] }
        let q = Array(letters.utf8)

        // 1. 音节级整词匹配：全拼 / 首字母 / 半截 + 混着打，全部支持
        var hits: [(line: Int, score: Double, rest: Int, unfilled: Int)] = []
        hits.reserveCapacity(96)
        let bytes = lexicon.rawBytes
        let starts = lexicon.rawLineStarts
        let n = starts.count
        var i = 0
        while i < n {
            let s = Int(starts[i])
            let e = i + 1 < n ? Int(starts[i + 1]) : bytes.count
            var keyEnd = s
            while keyEnd < e && bytes[keyEnd] != 0x09 { keyEnd += 1 }   // 音节键到 \t 为止
            if s < keyEnd && bytes[s] == q[0],
               let m = CandidateEngine.matchWord(bytes: bytes, from: s, to: keyEnd, query: q, allowPredict: q.count <= 3),
               m.rest <= 2 {
                let freq = lexicon.freq(ofLine: i)
                var sc = log10(Double(freq) + 1)
                if m.exactFull { sc += 1.30 }
                else if m.allInitials { sc += 0.50 }
                else if m.partial { sc += 0.20 }
                sc -= CandidateEngine.restPenalty * Double(m.rest)
                sc -= CandidateEngine.predictPenalty * Double(m.unfilled)
                hits.append((i, sc, m.rest, m.unfilled))
            }
            i += 1
        }
        // 有「整词打完」的结果时，就不再塞"词+尾巴"和低分噪声，避免候选栏乱
        let cleanCount = hits.reduce(0) { $0 + (($1.rest == 0 && $1.score > 0.8) ? 1 : 0) }
        hits = hits.filter { h in
            if h.score < 0.8 { return false }
            if h.rest > 0 { return cleanCount < 4 }
            return true
        }
        hits.sort { $0.score > $1.score }
        if cleanCount < 4 { hits = Array(hits.prefix(limit)) }

        // 2. 展开词、叠加学习权重、去重（同词只留一次）
        var arr: [Candidate] = []
        var seen = Set<String>()
        arr.reserveCapacity(min(limit, hits.count))
        for h in hits {
            if arr.count >= limit { break }
            let word = lexicon.word(ofLine: h.line)
            if word.isEmpty || seen.contains(word) { continue }
            seen.insert(word)
            var sc = h.score
            if word.count > 4 { sc -= 0.35 }
            sc += user.uniBoost(word) + user.biBoost(prev: prev, word)
            let tail = h.rest > 0 ? String(decoding: q[(q.count - h.rest)...], as: UTF8.self) : ""
            arr.append(Candidate(text: word, score: sc,
                                 kind: h.unfilled > 0 ? 1 : 0, rest: tail))
        }
        arr.sort { a, b in
            if abs(a.score - b.score) < 0.0001 { return a.text.count < b.text.count }
            return a.score > b.score
        }

        // 2.9 一个整词都对不上（我要 / 中国人 / 我们要吃饭 这类），走多词拼接兜底
        if arr.isEmpty {
            var taken = 0
            for (text, score) in bestPaths(letters, prev: prev, nbest: 4) {
                if taken >= 2 { break }
                if text.isEmpty || seen.contains(text) { continue }
                seen.insert(text)
                arr.append(Candidate(text: text, score: score, kind: 0))
                taken += 1
            }
            arr.sort { $0.score > $1.score }
        }

        // 3. 片段记忆（邮箱 / 电话 / 地址）压在最前
        let snippets = user.matchedSnippets(for: letters)
        if !snippets.isEmpty {
            var head = snippets.map { Candidate(text: $0.0.text, score: $0.1, kind: 2) }
            head.append(contentsOf: arr.filter { c in !head.contains(where: { $0.text == c.text }) })
            arr = head
        }

        // 4. 原始字母（英文/账号直接上屏）永远放最后
        arr.append(Candidate(text: letters, score: CandidateEngine.rawScore, kind: 3))
        return Array(arr.prefix(limit))
    }

    /// 音节级匹配结果
    private struct WordMatch {
        var exactFull = false     // 输入正好等于整个词的拼音（xianyue → 弦月）
        var allInitials = false   // 输入正好等于每个音节的首字母（nh → 你好）
        var partial = false       // 最后一个音节只打了一半（nih → 你好）
        var rest = 0              // 词打完了、后面还多打的字母个数（nihaow → 你好 + w）
        var unfilled = 0          // 少打了几个音节（w → 我们，缺 1 个）
    }

    /// 用「每个音节要么整段、要么首字母」的方式去对一条词条的拼音键，
    /// 最后一段允许只打一半（打不完全，也能猜）。
    private static func matchWord(bytes: [UInt8], from s: Int, to e: Int,
                                  query q: [UInt8], allowPredict: Bool) -> WordMatch? {
        var reach: [Int] = [0]
        var pos = s
        var sylCount = 0
        var usedFullAll = true
        var partialHit = false
        var bestEnd = -1
        let nq = q.count
        while pos < e {
            var sylEnd = pos
            while sylEnd < e && bytes[sylEnd] != 0x27 { sylEnd += 1 }   // '
            let sylLen = sylEnd - pos
            if sylLen == 0 { return nil }
            sylCount += 1
            let isLast = sylEnd >= e
            var next: [Int] = []
            next.reserveCapacity(reach.count * 2)
            for p in reach {
                if p >= nq { continue }
                // 只打首字母
                if bytes[pos] == q[p] {
                    next.append(p + 1)
                    usedFullAll = false
                }
                // 整段音节
                if p + sylLen <= nq {
                    var ok = true
                    var t = 0
                    while t < sylLen {
                        if bytes[pos + t] != q[p + t] { ok = false; break }
                        t += 1
                    }
                    if ok { next.append(p + sylLen) }
                }
                // 最后一段只打了一半
                if isLast {
                    let rem = nq - p
                    if rem > 0 && rem < sylLen {
                        var ok = true
                        var t = 0
                        while t < rem {
                            if bytes[pos + t] != q[p + t] { ok = false; break }
                            t += 1
                        }
                        if ok { partialHit = true; bestEnd = nq }
                    }
                }
            }
            if next.isEmpty { break }
            reach = next
            pos = sylEnd + 1
        }
        // 音节全部用完：取最长匹配位置
        var consumed = -1
        var unfilled = 0
        if pos >= e {
            for p in reach where p <= nq { if p > consumed { consumed = p } }
        } else if allowPredict && partialHit == false {
            // 只打了前几个音节（w → 我们）：允许预测，缺的音节按个数扣分
            for p in reach where p <= nq { if p > consumed { consumed = p } }
            if consumed > 0 {
                var left = 0
                var k = pos
                while k < e { if bytes[k] == 0x27 { left += 1 }; k += 1 }
                unfilled = left + 1
            }
        }
        if consumed < 0 {
            if partialHit && bestEnd == nq { consumed = nq } else { return nil }
        }

        var m = WordMatch()
        let fullLen = e - s - (sylCount - 1)   // 去掉分隔符的拼音总长
        m.exactFull = !partialHit && usedFullAll && consumed == fullLen
        m.allInitials = !partialHit && consumed == sylCount
        m.partial = partialHit
        m.rest = nq - consumed
        m.unfilled = unfilled
        return m
    }

    // MARK: - 词级 DAG

    private func buildEdges(_ letters: String) -> [Int: [Edge]] {
        let n = letters.count
        var bucket: [Int: [String: (end: Int, freq: Int32)]] = [:]

        func add(_ start: Int, _ end: Int, _ word: String, _ freq: Int32) {
            var words = bucket[start] ?? [:]
            if let old = words[word], old.freq >= freq {
                // 保留更高词频
            } else {
                words[word] = (end, freq)
            }
            bucket[start] = words
        }

        for path in segmenter.paths(letters) {
            let m = path.count
            for i in 0..<m {
                let start = path[i].start
                if path[i].partial {
                    if i > 0 {
                        let pref = path[0..<i].map { $0.text }
                        for k in lexicon.rawKeys(prefix: path[i].text, singleOnly: true, limit: 30) {
                            let full = (pref + [k]).joined(separator: "'")
                            for e in lexicon.entries(forKey: full).prefix(3) {
                                add(path[0].start, n, e.word, e.freq)
                            }
                        }
                    }
                    for k in lexicon.rawKeys(prefix: path[i].text, singleOnly: true, limit: 30) {
                        for e in lexicon.entries(forKey: k).prefix(2) {
                            add(start, n, e.word, e.freq)
                        }
                    }
                    continue
                }
                let upper = min(i + 4, m)
                for j in i..<upper {
                    if path[j].partial { break }
                    let end = path[j].start + path[j].text.count
                    var parts: [String] = []
                    for k in i...j { parts.append(path[k].text) }
                    let key = parts.joined(separator: "'")
                    for e in lexicon.entries(forKey: key).prefix(4) {
                        add(start, end, e.word, e.freq)
                    }
                }
            }
        }

        var result: [Int: [Edge]] = [:]
        for (start, words) in bucket {
            result[start] = words.map { Edge(end: $0.value.end, word: $0.key, freq: $0.value.freq) }
        }
        return result
    }

    private func bestPaths(_ letters: String, prev: String, nbest: Int = 8) -> [(String, Double)] {
        let n = letters.count
        let edges = buildEdges(letters)
        guard !edges.isEmpty else { return [] }
        let first = edges.keys.min() ?? 0

        var memo = [Double](repeating: -1e9, count: n + 2)
        var done = [Bool](repeating: false, count: n + 2)

        func suffixBest(_ pos: Int) -> Double {
            if done[pos] { return memo[pos] }
            var best = -1e9
            if let list = edges[pos] {
                for e in list {
                    var s = log10(Double(e.freq) + 1)
                        + CandidateEngine.lenBonus * Double(max(0, e.word.count - 1))
                        + user.uniBoost(e.word)
                    if e.end < n {
                        s += suffixBest(e.end) - CandidateEngine.joinLog
                    }
                    if s > best { best = s }
                }
            }
            done[pos] = true
            memo[pos] = best
            return best
        }

        var results: [(String, Double)] = []
        let cap = nbest * 4

        func dfs(_ pos: Int, _ text: String, _ score: Double, _ depth: Int) {
            if results.count >= cap || depth > 6 { return }
            if pos >= n {
                results.append((text, score))
                return
            }
            guard let list = edges[pos] else { return }
            var items: [(rank: Double, score: Double, end: Int, word: String)] = []
            items.reserveCapacity(list.count)
            for e in list {
                var s = log10(Double(e.freq) + 1)
                    + CandidateEngine.lenBonus * Double(max(0, e.word.count - 1))
                    + user.uniBoost(e.word)
                if depth == 0 {
                    s += user.biBoost(prev: prev, e.word)
                } else {
                    s -= CandidateEngine.joinLog
                }
                let rest = e.end < n ? suffixBest(e.end) - CandidateEngine.joinLog : 0
                items.append((s + rest, s, e.end, e.word))
            }
            items.sort { $0.rank > $1.rank }
            for item in items.prefix(3) {
                dfs(item.end, text + item.word, score + item.score, depth + 1)
                if results.count >= cap { return }
            }
        }

        dfs(first, "", 0, 0)
        results.sort { $0.1 > $1.1 }

        var out: [(String, Double)] = []
        var seen = Set<String>()
        for (text, score) in results {
            if seen.contains(text) { continue }
            seen.insert(text)
            out.append((text, score))
            if out.count >= nbest { break }
        }
        return out
    }

    // MARK: - 简拼

    private func abbrEdges(_ letters: String) -> [Int: [String: AbbrEdge]] {
        let chars = Array(letters)
        let n = chars.count
        var edges: [Int: [String: AbbrEdge]] = [:]
        let alpha = Array("abcdefghijklmnopqrstuvwxyz")
        var i = 0
        while i < n {
            let maxL = min(5, n - i)
            var L = 1
            while L <= maxL {
                let sub = String(chars[i..<(i + L)])
                for e in lexicon.abbrExact(sub, limit: 6) {
                    var words = edges[i] ?? [:]
                    if let old = words[e.word], old.freq >= e.freq {
                        // 保留高频
                    } else {
                        words[e.word] = AbbrEdge(end: i + L, word: e.word, freq: e.freq, ext: 0)
                    }
                    edges[i] = words
                }
                if i + L == n {
                    for c in alpha {
                        for e in lexicon.abbrExact(sub + String(c), limit: 2) {
                            var words = edges[i] ?? [:]
                            if let old = words[e.word], old.freq >= e.freq {
                                // 保留高频
                            } else {
                                words[e.word] = AbbrEdge(end: n, word: e.word, freq: e.freq, ext: 1)
                            }
                            edges[i] = words
                        }
                    }
                }
                L += 1
            }
            i += 1
        }
        return edges
    }

    private func abbrCandidates(_ letters: String, prev: String, nbest: Int = 6) -> [(String, Double)] {
        let chars = Array(letters)
        let n = chars.count
        guard n > 0, n <= 16 else { return [] }
        let edges = abbrEdges(letters)
        if edges.isEmpty { return [] }

        var results: [(String, Double)] = []

        func dfs(_ pos: Int, _ text: String, _ score: Double, _ depth: Int) {
            if results.count >= 40 || depth > 4 { return }
            if pos >= n {
                results.append((text, score))
                return
            }
            guard let words = edges[pos] else { return }
            var items: [(Double, Int, String)] = []
            items.reserveCapacity(words.count)
            for (w, e) in words {
                var s = log10(Double(e.freq) + 1)
                    + CandidateEngine.lenBonus * Double(max(0, w.count - 1))
                    + user.uniBoost(w)
                    - CandidateEngine.abbrPenalty * e.ext
                if w.count == 1 && !(depth == 0 && e.end == n) {
                    s -= CandidateEngine.abbrSinglePen
                }
                if depth == 0 && e.end == n {
                    s += CandidateEngine.abbrFullBonus
                }
                if depth == 0 {
                    s += user.biBoost(prev: prev, w)
                } else {
                    s -= CandidateEngine.abbrJoin
                }
                items.append((s, e.end, w))
            }
            items.sort { $0.0 > $1.0 }
            for item in items.prefix(3) {
                dfs(item.1, text + item.2, score + item.0, depth + 1)
                if results.count >= 40 { return }
            }
        }

        dfs(0, "", 0, 0)
        results.sort { $0.1 > $1.1 }
        var out: [(String, Double)] = []
        var seen = Set<String>()
        for r in results {
            if seen.contains(r.0) { continue }
            seen.insert(r.0)
            out.append(r)
            if out.count >= nbest { break }
        }
        return out
    }

    /// 前段当首字母、后段当全拼
    private func hybrid(_ letters: String, prev: String, keep: Int = 10) -> [(String, Double)] {
        let chars = Array(letters)
        let n = chars.count
        guard n >= 3 else { return [] }
        var out: [(String, Double)] = []
        var p = 1
        while p < n - 1 {
            let head = String(chars[0..<p])
            let tail = String(chars[p...])
            let heads = abbrCandidates(head, prev: prev, nbest: 3)
            if !heads.isEmpty {
                let tails = bestPaths(tail, prev: "", nbest: 3)
                for h in heads {
                    for t in tails {
                        if h.0.hasSuffix(t.0) || t.0.hasPrefix(h.0) { continue }
                        out.append((h.0 + t.0, h.1 + t.1 - CandidateEngine.joinLog))
                    }
                }
            }
            p += 1
        }
        out.sort { $0.1 > $1.1 }
        return Array(out.prefix(keep))
    }

    // MARK: - 联想

    func nextWords(after word: String) -> [String] {
        user.nextWords(after: word)
    }
}
