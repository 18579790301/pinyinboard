import Foundation

/// 词条：拼音键 + 词 + 词频
struct DictEntry {
    let key: String
    let word: String
    let freq: Int32
}

/// 词库：dict.tsv 以紧凑字节表常驻内存（约 2MB 数据 + 94k×4B 行偏移），
/// 检索走二分，不预先解析成对象，键盘扩展的内存占用可以压在 10MB 以内。
final class Lexicon {

    static let shared = Lexicon()

    private let bytes: [UInt8]
    private let lineStarts: [Int32]
    private let lineCount: Int

    private(set) var syllables: Set<String> = []
    private(set) var syllablePrefixes: Set<String> = []
    private(set) var maxSyllableLength: Int = 6

    private var entryCache: [String: [DictEntry]] = [:]

    // MARK: - 简拼索引（每个音节取首字母：我的 -> wd，今天天气 -> jttq）
    private var abbrBytes: [UInt8] = []
    private var abbrStarts: [Int32] = []
    private var abbrLine: [Int32] = []
    private var abbrCache: [String: [DictEntry]] = [:]

    private static let extraSyllables = [
        "n", "ng", "m", "hm", "hng", "o", "yo", "lo", "den", "nou",
        "fiao", "kei", "shei", "zhei", "cei", "rua", "chua", "eng"
    ]

    init() {
        var raw: [UInt8] = []
        if let url = Bundle(for: Lexicon.self).url(forResource: "dict", withExtension: "tsv"),
           let data = try? Data(contentsOf: url) {
            raw = [UInt8](data)
        }
        // 调试/命令行自测用：环境变量指定词库路径
        if raw.isEmpty,
           let p = ProcessInfo.processInfo.environment["PINYIN_DICT"],
           let data = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            raw = [UInt8](data)
        }
        bytes = raw

        var starts: [Int32] = []
        if !raw.isEmpty {
            starts.reserveCapacity(raw.count / 22)
            starts.append(0)
            var i = 0
            while i < raw.count {
                if raw[i] == 10 && i + 1 < raw.count {
                    starts.append(Int32(i + 1))
                }
                i += 1
            }
        }
        lineStarts = starts
        lineCount = starts.count

        var syl = Set<String>()
        var prefixes = Set<String>()
        var maxLen = 2
        var line = 0
        while line < lineCount {
            let r = keyRange(line)
            if r.count > 0 && !containsByte(r, 39) {   // 39 = '
                let s = String(decoding: bytes[r], as: UTF8.self)
                syl.insert(s)
                if s.count > maxLen { maxLen = s.count }
                var idx = s.startIndex
                while idx < s.endIndex {
                    prefixes.insert(String(s[s.startIndex...idx]))
                    idx = s.index(after: idx)
                }
            }
            line += 1
        }
        for e in Lexicon.extraSyllables {
            syl.insert(e)
            if e.count > maxLen { maxLen = e.count }
            var idx = e.startIndex
            while idx < e.endIndex {
                prefixes.insert(String(e[e.startIndex...idx]))
                idx = e.index(after: idx)
            }
        }
        syllables = syl
        syllablePrefixes = prefixes
        maxSyllableLength = maxLen

        buildAbbrIndex()
    }

    /// 建简拼索引：abbr -> 词条行号，按 (abbr, 词频降序) 排好，检索走二分
    private func buildAbbrIndex() {
        guard !bytes.isEmpty else { return }
        var items: [(String, Int32, Int32)] = []
        items.reserveCapacity(lineCount)
        var ln = 0
        while ln < lineCount {
            let r = keyRange(ln)
            if r.count > 0 {
                var ab: [UInt8] = []
                ab.reserveCapacity(8)
                var first = true
                var i = r.lowerBound
                while i < r.upperBound {
                    let b = bytes[i]
                    if b == 39 {
                        first = true
                    } else if first {
                        ab.append(b)
                        first = false
                    }
                    i += 1
                }
                var t = r.upperBound + 1
                while t < bytes.count && bytes[t] != 9 { t += 1 }
                var e = t + 1
                while e < bytes.count && bytes[e] != 10 { e += 1 }
                let f = Int32(String(decoding: bytes[(t + 1)..<e], as: UTF8.self)) ?? 1
                if !ab.isEmpty {
                    items.append((String(decoding: ab, as: UTF8.self), f, Int32(ln)))
                }
            }
            ln += 1
        }
        items.sort { a, b in
            if a.0 != b.0 { return a.0 < b.0 }
            return a.1 > b.1
        }
        var kb: [UInt8] = []
        kb.reserveCapacity(items.count * 3)
        var st: [Int32] = []
        st.reserveCapacity(items.count)
        var dl: [Int32] = []
        dl.reserveCapacity(items.count)
        for it in items {
            st.append(Int32(kb.count))
            kb.append(contentsOf: it.0.utf8)
            kb.append(10)
            dl.append(it.2)
        }
        abbrBytes = kb
        abbrStarts = st
        abbrLine = dl
    }

    // MARK: - 字节工具

    private func keyRange(_ line: Int) -> Range<Int> {
        let s = Int(lineStarts[line])
        var e = s
        while e < bytes.count && bytes[e] != 9 { e += 1 }   // 9 = \t
        return s..<e
    }

    private func containsByte(_ r: Range<Int>, _ b: UInt8) -> Bool {
        var i = r.lowerBound
        while i < r.upperBound {
            if bytes[i] == b { return true }
            i += 1
        }
        return false
    }

    private func syllableCount(_ r: Range<Int>) -> Int {
        var n = 1
        var i = r.lowerBound
        while i < r.upperBound {
            if bytes[i] == 39 { n += 1 }
            i += 1
        }
        return n
    }

    /// 行 key 与 p 的字典序比较
    private func compareKey(_ line: Int, _ p: [UInt8]) -> Int {
        let r = keyRange(line)
        var i = r.lowerBound
        var j = 0
        while i < r.upperBound && j < p.count {
            let a = bytes[i]
            let b = p[j]
            if a != b { return a < b ? -1 : 1 }
            i += 1
            j += 1
        }
        if j < p.count { return -1 }
        if i < r.upperBound { return 1 }
        return 0
    }

    private func lowerBound(_ p: [UInt8]) -> Int {
        var lo = 0
        var hi = lineCount
        while lo < hi {
            let mid = (lo + hi) / 2
            if compareKey(mid, p) < 0 { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func lineKeyStartsWith(_ line: Int, _ p: [UInt8]) -> Bool {
        let r = keyRange(line)
        if r.count < p.count { return false }
        var i = r.lowerBound
        for b in p {
            if bytes[i] != b { return false }
            i += 1
        }
        return true
    }

    private func parseLine(_ line: Int) -> DictEntry {
        let s = Int(lineStarts[line])
        var t1 = s
        while t1 < bytes.count && bytes[t1] != 9 { t1 += 1 }
        var t2 = t1 + 1
        while t2 < bytes.count && bytes[t2] != 9 { t2 += 1 }
        var e = t2 + 1
        while e < bytes.count && bytes[e] != 10 { e += 1 }
        let key = String(decoding: bytes[s..<t1], as: UTF8.self)
        let word = String(decoding: bytes[(t1 + 1)..<t2], as: UTF8.self)
        let freq = Int32(String(decoding: bytes[(t2 + 1)..<e], as: UTF8.self)) ?? 1
        return DictEntry(key: key, word: word, freq: max(1, freq))
    }

    // MARK: - 查询

    /// 精确匹配某个拼音键，结果按词频降序
    func entries(forKey key: String) -> [DictEntry] {
        if let c = entryCache[key] { return c }
        var out: [DictEntry] = []
        if !bytes.isEmpty {
            let kb = Array(key.utf8)
            var i = lowerBound(kb)
            while i < lineCount && compareKey(i, kb) == 0 {
                out.append(parseLine(i))
                i += 1
            }
        }
        if entryCache.count > 3000 { entryCache.removeAll(keepingCapacity: true) }
        entryCache[key] = out
        return out
    }

    /// 同音节边界上的扩展：key 本身，或 key + "'…"
    func extendedKeys(forKey key: String, limit: Int = 40) -> [(syllables: Int, key: String)] {
        var out: [(Int, String)] = []
        if bytes.isEmpty { return out }
        let kb = Array(key.utf8)
        var i = lowerBound(kb)
        while i < lineCount && out.count < limit {
            guard lineKeyStartsWith(i, kb) else { break }
            let r = keyRange(i)
            let boundary = (r.count == kb.count)
                || (r.count > kb.count && bytes[r.lowerBound + kb.count] == 39)
            if boundary {
                out.append((syllableCount(r), String(decoding: bytes[r], as: UTF8.self)))
            }
            i += 1
        }
        return out
    }

    /// 原始前缀匹配（拼音没打完时用）
    func rawKeys(prefix: String, singleOnly: Bool = false, limit: Int = 40) -> [String] {
        var out: [String] = []
        if bytes.isEmpty { return out }
        let kb = Array(prefix.utf8)
        var i = lowerBound(kb)
        while i < lineCount && out.count < limit {
            guard lineKeyStartsWith(i, kb) else { break }
            let r = keyRange(i)
            if !singleOnly || !containsByte(r, 39) {
                out.append(String(decoding: bytes[r], as: UTF8.self))
            }
            i += 1
        }
        return out
    }

    func isSyllable(_ s: String) -> Bool {
        syllables.contains(s)
    }

    func isSyllablePrefix(_ s: String) -> Bool {
        syllablePrefixes.contains(s)
    }

    // MARK: - 简拼检索

    private func compareAbbr(_ idx: Int, _ p: [UInt8]) -> Int {
        let s = Int(abbrStarts[idx])
        var e = s
        while e < abbrBytes.count && abbrBytes[e] != 10 { e += 1 }
        var i = s
        var j = 0
        while i < e && j < p.count {
            let a = abbrBytes[i]
            let b = p[j]
            if a != b { return a < b ? -1 : 1 }
            i += 1
            j += 1
        }
        if j < p.count { return -1 }
        if i < e { return 1 }
        return 0
    }

    /// 首字母键恰好等于 p 的词条（同键内按词频降序）
    func abbrExact(_ p: String, limit: Int = 8) -> [DictEntry] {
        if p.isEmpty || abbrStarts.isEmpty { return [] }
        let cacheKey = p + "#" + String(limit)
        if let c = abbrCache[cacheKey] { return c }
        let pb = Array(p.utf8)
        var lo = 0
        var hi = abbrStarts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if compareAbbr(mid, pb) < 0 { lo = mid + 1 } else { hi = mid }
        }
        var out: [DictEntry] = []
        var i = lo
        while i < abbrStarts.count && out.count < limit && compareAbbr(i, pb) == 0 {
            out.append(parseLine(Int(abbrLine[i])))
            i += 1
        }
        if abbrCache.count > 3000 { abbrCache.removeAll(keepingCapacity: true) }
        abbrCache[cacheKey] = out
        return out
    }

    var isEmpty: Bool { lineCount == 0 }
}
