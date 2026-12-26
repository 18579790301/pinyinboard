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
    private var lineStarts: [Int32] = []
    private var lineCount = 0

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
        bytes = Lexicon.loadTSV()

        if let idx = Lexicon.loadIndex() {
            // 离线索引：零解析读入，运行时不再做排序与字符串分配
            let n = Int(Lexicon.u32(idx, 4))
            let syllLen = Int(Lexicon.u32(idx, 8))
            let abbrCount = Int(Lexicon.u32(idx, 12))
            let lineOff = Int(Lexicon.u32(idx, 16))
            let syllOff = Int(Lexicon.u32(idx, 20))
            let abbrStartsOff = Int(Lexicon.u32(idx, 24))
            let abbrLinesOff = Int(Lexicon.u32(idx, 28))
            let abbrBlobOff = Int(Lexicon.u32(idx, 32))
            let abbrBlobLen = Int(Lexicon.u32(idx, 36))

            var ls: [Int32] = []
            ls.reserveCapacity(n)
            var i = 0
            while i < n {
                ls.append(Int32(bitPattern: Lexicon.u32(idx, lineOff + i * 4)))
                i += 1
            }
            lineStarts = ls
            lineCount = n

            var syl = Set<String>()
            syl.reserveCapacity(512)
            var maxLen = 2
            for part in String(decoding: Array(idx[syllOff..<(syllOff + syllLen)]), as: UTF8.self)
                .split(separator: "\n") {
                let t = String(part)
                if t.isEmpty { continue }
                syl.insert(t)
                if t.count > maxLen { maxLen = t.count }
            }
            syllables = syl
            maxSyllableLength = maxLen

            var prefixes = Set<String>()
            for t in syl {
                var k = t.startIndex
                while k < t.endIndex {
                    prefixes.insert(String(t[t.startIndex...k]))
                    k = t.index(after: k)
                }
            }
            syllablePrefixes = prefixes

            var st: [Int32] = []
            st.reserveCapacity(abbrCount + 1)
            i = 0
            while i <= abbrCount {
                st.append(Int32(bitPattern: Lexicon.u32(idx, abbrStartsOff + i * 4)))
                i += 1
            }
            var dl: [Int32] = []
            dl.reserveCapacity(abbrCount)
            i = 0
            while i < abbrCount {
                dl.append(Int32(bitPattern: Lexicon.u32(idx, abbrLinesOff + i * 4)))
                i += 1
            }
            abbrStarts = st
            abbrLine = dl
            abbrBytes = Array(idx[abbrBlobOff..<(abbrBlobOff + abbrBlobLen)])
            return
        }

        // 兜底（没有 dict.idx 时按老办法现建，主要给命令行自测用）
        buildInMemory()
    }

    // MARK: - 载入

    private static func loadTSV() -> [UInt8] {
        if let url = Bundle(for: Lexicon.self).url(forResource: "dict", withExtension: "tsv"),
           let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return [UInt8](data)
        }
        if let p = ProcessInfo.processInfo.environment["PINYIN_DICT"],
           let data = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            return [UInt8](data)
        }
        return []
    }

    private static func loadIndex() -> [UInt8]? {
        if let url = Bundle(for: Lexicon.self).url(forResource: "dict", withExtension: "idx"),
           let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            let a = [UInt8](data)
            if a.count > 40 && a[0] == 0x50 && a[1] == 0x42 && a[2] == 0x58 && a[3] == 0x31 {
                return a
            }
        }
        if let p = ProcessInfo.processInfo.environment["PINYIN_DICT"] {
            let idxPath = (p as NSString).deletingPathExtension + ".idx"
            if let data = try? Data(contentsOf: URL(fileURLWithPath: idxPath),
                                    options: .mappedIfSafe) {
                let a = [UInt8](data)
                if a.count > 40 && a[0] == 0x50 && a[1] == 0x42 && a[2] == 0x58 && a[3] == 0x31 {
                    return a
                }
            }
        }
        return nil
    }

    private static func u32(_ a: [UInt8], _ o: Int) -> UInt32 {
        UInt32(a[o]) | (UInt32(a[o + 1]) << 8) | (UInt32(a[o + 2]) << 16) | (UInt32(a[o + 3]) << 24)
    }

    private func buildInMemory() {
        var starts: [Int32] = []
        if !bytes.isEmpty {
            starts.reserveCapacity(bytes.count / 22)
            starts.append(0)
            var i = 0
            while i < bytes.count {
                if bytes[i] == 10 && i + 1 < bytes.count {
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

    /// 词条总数（自检/状态显示用）
    var entryCount: Int { lineCount }

    // MARK: - 全表顺序扫描（音节级匹配用）

    /// 原始字节表（每行 `音节'音节\t词\t词频`），供精确到音节的匹配算法直接按字节比较，
    /// 避免每次按键都构造 9 万个 String。
    var rawBytes: [UInt8] { bytes }
    var rawLineStarts: [Int32] { lineStarts }

    /// 只取词频，不构造字符串（候选扫描时每行都要读）
    func freq(ofLine i: Int) -> Int32 {
        guard i >= 0 && i < lineCount else { return 0 }
        let s = Int(lineStarts[i])
        let e = i + 1 < lineCount ? Int(lineStarts[i + 1]) : bytes.count
        var t1 = s
        while t1 < e && bytes[t1] != 0x09 { t1 += 1 }
        var t2 = t1 + 1
        while t2 < e && bytes[t2] != 0x09 { t2 += 1 }
        guard t2 < e else { return 0 }
        var freq: Int32 = 0
        var k = t2 + 1
        while k < e && bytes[k] != 0x0A && bytes[k] != 0x0D {
            let d = Int32(bytes[k] - 0x30)
            if d < 0 || d > 9 { break }
            freq = freq * 10 + d
            k += 1
        }
        return freq
    }

    /// 取某一行的词（只在真正要显示时才调用）
    func word(ofLine i: Int) -> String {
        guard i >= 0 && i < lineCount else { return "" }
        let s = Int(lineStarts[i])
        let e = i + 1 < lineCount ? Int(lineStarts[i + 1]) : bytes.count
        var t1 = s
        while t1 < e && bytes[t1] != 0x09 { t1 += 1 }
        var t2 = t1 + 1
        while t2 < e && bytes[t2] != 0x09 { t2 += 1 }
        guard t2 <= e, t1 + 1 <= t2 else { return "" }
        return String(decoding: bytes[(t1 + 1)..<t2], as: UTF8.self)
    }

    /// 取某一行的拼音键（zhu'feng'ding）
    func keyText(ofLine i: Int) -> String {
        guard i >= 0 && i < lineCount else { return "" }
        let s = Int(lineStarts[i])
        let e = i + 1 < lineCount ? Int(lineStarts[i + 1]) : bytes.count
        var t1 = s
        while t1 < e && bytes[t1] != 0x09 { t1 += 1 }
        return String(decoding: bytes[s..<t1], as: UTF8.self)
    }

    /// 词有几个汉字（不分配字符串，扫描时用）
    /// 词条第一个字的 Unicode 标量（查接缝时不做字符串解析，热路径用）
    func firstScalar(ofLine i: Int) -> UInt32 {
        guard i >= 0 && i < lineCount else { return 0 }
        let s = Int(lineStarts[i])
        let e = i + 1 < lineCount ? Int(lineStarts[i + 1]) : bytes.count
        var t = s
        while t < e && bytes[t] != 0x09 { t += 1 }
        t += 1
        guard t < e else { return 0 }
        let b0 = bytes[t]
        if b0 < 0x80 { return UInt32(b0) }
        if b0 & 0xE0 == 0xC0, t + 1 < e {
            return (UInt32(b0 & 0x1F) << 6) | UInt32(bytes[t + 1] & 0x3F)
        }
        if b0 & 0xF0 == 0xE0, t + 2 < e {
            return (UInt32(b0 & 0x0F) << 12) | (UInt32(bytes[t + 1] & 0x3F) << 6) | UInt32(bytes[t + 2] & 0x3F)
        }
        if b0 & 0xF8 == 0xF0, t + 3 < e {
            return (UInt32(b0 & 0x07) << 18) | (UInt32(bytes[t + 1] & 0x3F) << 12)
                | (UInt32(bytes[t + 2] & 0x3F) << 6) | UInt32(bytes[t + 3] & 0x3F)
        }
        return 0
    }

    func wordLength(ofLine i: Int) -> Int {
        guard i >= 0 && i < lineCount else { return 0 }
        let s = Int(lineStarts[i])
        let e = i + 1 < lineCount ? Int(lineStarts[i + 1]) : bytes.count
        var t1 = s
        while t1 < e && bytes[t1] != 0x09 { t1 += 1 }
        var t2 = t1 + 1
        while t2 < e && bytes[t2] != 0x09 { t2 += 1 }
        var count = 0
        var k = t1 + 1
        while k < t2 {
            let b = bytes[k]
            if b & 0xC0 != 0x80 { count += 1 }   // UTF-8 首字节
            k += 1
        }
        return count
    }

    /// 把某一行切成（音节键字节范围、词、词频），失败返回 nil
    func fields(ofLine i: Int) -> (keyRange: Range<Int>, word: String, freq: Int32)? {
        guard i >= 0 && i < lineCount else { return nil }
        let s = Int(lineStarts[i])
        let e = i + 1 < lineCount ? Int(lineStarts[i + 1]) : bytes.count
        guard s < e else { return nil }
        var t1 = s
        while t1 < e && bytes[t1] != 0x09 { t1 += 1 }          // '\t'
        var t2 = t1 + 1
        while t2 < e && bytes[t2] != 0x09 { t2 += 1 }
        guard t1 < e, t2 < e else { return nil }
        var nl = t2 + 1
        while nl < e && bytes[nl] != 0x0A && bytes[nl] != 0x0D { nl += 1 }
        let word = String(decoding: bytes[(t1 + 1)..<t2], as: UTF8.self)
        var freq: Int32 = 0
        var k = t2 + 1
        while k < nl {
            let d = Int32(bytes[k] - 0x30)
            if d < 0 || d > 9 { break }
            freq = freq * 10 + d
            k += 1
        }
        return (s..<t1, word, freq)
    }
}
