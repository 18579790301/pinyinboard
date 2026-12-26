import Foundation

/// 词二元语言模型：P(下一个词 | 上一个词)，从真实中文语料统计而来。
/// 只用来判断「这几个词连在一起像不像人说的话」，词本身的可信度仍由词频决定。
/// 文件 wlm.bin：magic "PBLW" + 版本 + 行数 + 每行（前词行号, 个数, 个数×(后词行号, 分数)）
final class WordLM {

    static let shared = WordLM()

    /// 表里查不到的词对：几乎没人这么连着说，给一个明确的惩罚基线
    static let unknownScore = -2.2

    private var prevs: [Int32] = []
    private var starts: [Int32] = []
    private var lens: [UInt8] = []
    private var nexts: [Int32] = []
    private var scores: [Int8] = []

    var isLoaded: Bool { !prevs.isEmpty }
    var rowCount: Int { prevs.count }

    init() {
        guard let data = WordLM.loadData(), data.count > 9 else { return }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x50, bytes[1] == 0x42, bytes[2] == 0x4C, bytes[3] == 0x57 else { return }
        let n = Int(WordLM.u32(bytes, 5))
        guard n > 0 else { return }

        prevs.reserveCapacity(n)
        starts.reserveCapacity(n)
        lens.reserveCapacity(n)

        var p = 9
        var cursor: Int32 = 0
        for _ in 0..<n {
            let prev = Int32(bitPattern: WordLM.u32(bytes, p)); p += 4
            let k = Int(bytes[p]); p += 1
            prevs.append(prev)
            starts.append(cursor)
            lens.append(UInt8(k))
            for _ in 0..<k {
                guard p + 5 <= bytes.count else { break }
                nexts.append(Int32(bitPattern: WordLM.u32(bytes, p))); p += 4
                scores.append(Int8(bitPattern: bytes[p])); p += 1
                cursor += 1
            }
        }

        // 行之间可能有空行（被剪掉的词），保证 prevs 严格递增以便二分
        var compactPrev: [Int32] = []
        var compactStart: [Int32] = []
        var compactLen: [UInt8] = []
        compactPrev.reserveCapacity(prevs.count)
        for i in 0..<prevs.count where lens[i] > 0 {
            compactPrev.append(prevs[i])
            compactStart.append(starts[i])
            compactLen.append(lens[i])
        }
        prevs = compactPrev
        starts = compactStart
        lens = compactLen
    }

    /// log10 P(next | prev)；表里没有就返回 nil
    func logProb(prev: Int32, next: Int32) -> Double? {
        guard !prevs.isEmpty else { return nil }
        var lo = 0
        var hi = prevs.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let v = prevs[mid]
            if v == prev {
                let s = Int(starts[mid])
                let k = Int(lens[mid])
                var i = s
                while i < s + k {
                    if nexts[i] == next { return Double(scores[i]) / 30.0 }
                    i += 1
                }
                return nil
            }
            if v < prev { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }

    /// 某个词后面最常跟的词（按概率从高到低），用于打完一个词后的联想
    func followers(of prev: Int32, limit: Int = 8) -> [Int32] {
        guard !prevs.isEmpty else { return [] }
        var lo = 0
        var hi = prevs.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let v = prevs[mid]
            if v == prev {
                let s = Int(starts[mid])
                let k = Int(lens[mid])
                var out: [(Int32, Int8)] = []
                for i in s..<(s + k) { out.append((nexts[i], scores[i])) }
                out.sort { $0.1 > $1.1 }
                return out.prefix(limit).map { $0.0 }
            }
            if v < prev { lo = mid + 1 } else { hi = mid - 1 }
        }
        return []
    }

    // MARK: - 读文件

    private static func loadData() -> Data? {
        if let url = Bundle(for: WordLM.self).url(forResource: "wlm", withExtension: "bin"),
           let d = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return d
        }
        if let p = ProcessInfo.processInfo.environment["PINYIN_WLM"],
           let d = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            return d
        }
        return nil
    }

    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        guard i + 3 < b.count else { return 0 }
        return UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }
}


/// 字邻接模型：真实中文里「某个字后面紧跟某个字」出现过几次。
/// 只用在词的接缝上（词内部不管），用来判断「这两个词连在一起是不是人话」。
/// 语料里一次都没出现过的组合（比如「谁」后面接「避」）会被判为不像人话。
final class CharLM {

    static let shared = CharLM()

    /// 语料里从没出现过的字对：直接判死刑
    static let neverScore = -3.0
    /// 「这个字的后继表被截断过，查不到不代表没接过」时的轻罚
    static let neverSoft = -0.35

    private var prevs: [UInt32] = []
    private var starts: [Int32] = []
    private var lens: [UInt8] = []
    private var nexts: [UInt32] = []
    private var scores: [Int8] = []

    var isLoaded: Bool { !prevs.isEmpty }

    init() {
        guard let data = CharLM.loadData(), data.count > 9 else { return }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x50, bytes[1] == 0x42, bytes[2] == 0x43, bytes[3] == 0x4C else { return }
        let n = Int(CharLM.u32(bytes, 5))
        guard n > 0 else { return }
        prevs.reserveCapacity(n)
        starts.reserveCapacity(n)
        lens.reserveCapacity(n)
        var p = 9
        var cursor: Int32 = 0
        for _ in 0..<n {
            let prev = CharLM.u32(bytes, p); p += 4
            let k = Int(bytes[p]); p += 1
            prevs.append(prev)
            starts.append(cursor)
            lens.append(UInt8(k))
            for _ in 0..<k {
                guard p + 5 <= bytes.count else { break }
                nexts.append(CharLM.u32(bytes, p)); p += 4
                scores.append(Int8(bitPattern: bytes[p])); p += 1
                cursor += 1
            }
        }
    }

    /// 该字的后继表是不是被截断过（建表时每行只留 top64）。
    /// 截断过的行查不到某个字，只能算「语料里少见」，不能算「从没这么接过」。
    func isSaturated(prev: UInt32) -> Bool {
        guard !prevs.isEmpty else { return false }
        var lo = 0
        var hi = prevs.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let v = prevs[mid]
            if v == prev { return Int(lens[mid]) >= CharLM.rowCap }
            if v < prev { lo = mid + 1 } else { hi = mid - 1 }
        }
        return false
    }

    static let rowCap = 64

    func logProb(prev: UInt32, next: UInt32) -> Double? {
        guard !prevs.isEmpty else { return nil }
        var lo = 0
        var hi = prevs.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let v = prevs[mid]
            if v == prev {
                let s = Int(starts[mid])
                let k = Int(lens[mid])
                for i in s..<(s + k) where nexts[i] == next {
                    return Double(scores[i]) / 30.0
                }
                return nil
            }
            if v < prev { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }

    private static func loadData() -> Data? {
        if let url = Bundle(for: CharLM.self).url(forResource: "clm", withExtension: "bin"),
           let d = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return d
        }
        if let p = ProcessInfo.processInfo.environment["PINYIN_CLM"],
           let d = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            return d
        }
        return nil
    }

    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        guard i + 3 < b.count else { return 0 }
        return UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }
}
