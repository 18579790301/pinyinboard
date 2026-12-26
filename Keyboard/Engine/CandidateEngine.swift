import Foundation

struct Candidate {
    let text: String
    let score: Double
    let kind: Int      // 0 常规 1 扩展预测 2 片段 3 原始字母
}

/// 候选引擎：音节切分 → 词级 DAG → n-best 组合，再叠加学习权重与片段记忆
final class CandidateEngine {

    static let lenBonus = 0.6
    static let joinLog = 7.0
    static let extPenalty = 2.5
    static let rawScore = 1.6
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

        var table: [String: (Double, Int)] = [:]
        func put(_ text: String, _ score: Double, _ kind: Int) {
            guard !text.isEmpty else { return }
            if let old = table[text], old.0 >= score { return }
            table[text] = (score, kind)
        }

        // 1. 词级 DAG 的 n-best 整句候选
        for (text, score) in bestPaths(letters, prev: prev) {
            put(text, score, 0)
        }

        // 1.2 简拼（首字母）：w -> 我的/我们，wd -> 我的，jttq -> 今天天气
        for (text, score) in abbrCandidates(letters, prev: prev) {
            put(text, score, 1)
        }

        // 1.3 混输：前段首字母 + 后段全拼（wdche -> 我的车）
        for (text, score) in hybrid(letters, prev: prev) {
            put(text, score, 1)
        }

        // 2. 输入没打完时的联想（ni → 你好 / 你们）
        for path in segmenter.paths(letters, maxPaths: 2) {
            if path.contains(where: { $0.partial }) { continue }
            let key = path.map { $0.text }.joined(separator: "'")
            let nin = path.count
            for (sylCount, extKey) in lexicon.extendedKeys(forKey: key, limit: 24) {
                let extra = max(0, sylCount - nin)
                for e in lexicon.entries(forKey: extKey).prefix(3) {
                    let ub = user.uniBoost(e.word)
                    let pen = CandidateEngine.extPenalty * (ub > 0 ? 0.35 : 1.0) * Double(extra)
                    let s = log10(Double(e.freq) + 1)
                        + CandidateEngine.lenBonus * Double(max(0, e.word.count - 1))
                        - pen + ub + user.biBoost(prev: prev, e.word)
                    put(e.word, s, 1)
                }
            }
        }

        // 3. 片段记忆（邮箱 / 电话 / 地址）
        for (sn, score) in user.matchedSnippets(for: letters) {
            put(sn.text, score, 2)
        }

        // 4. 已学到的接续词拼接：我的 → 我的车
        let base = table
        for (text, value) in base {
            let conts = user.continuations(text, limit: 2)
            for (i, nxt) in conts.enumerated() {
                put(text + nxt, value.0 - 0.15 - 0.6 * Double(i), 0)
            }
        }

        // 5. 原始字母（英文/账号直接上屏）
        put(letters, CandidateEngine.rawScore, 3)

        var arr = table.map { Candidate(text: $0.key, score: $0.value.0, kind: $0.value.1) }
        arr.sort { a, b in
            if abs(a.score - b.score) < 0.0001 { return a.text.count < b.text.count }
            return a.score > b.score
        }
        return Array(arr.prefix(limit))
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
