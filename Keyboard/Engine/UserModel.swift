import Foundation

/// 与 App 共享的存储：优先 App Group，没配置就退回本 target 的 UserDefaults（见 README）
enum SharedStore {
    static let appGroupID = "group.com.pinyinboard.shared"

    static var defaults: UserDefaults {
        if let d = UserDefaults(suiteName: appGroupID) { return d }
        return UserDefaults.standard
    }
}

/// 片段记忆：邮箱、电话、地址、验证码这类"输一次就想一键搞定"的串
struct Snippet: Codable, Equatable {
    var text: String
    var key: String          // 归一化后的字母数字串，用于前缀命中
    var count: Int
    var lastUsed: Double
}

/// 结构化词库快照，用于扫码同步
struct SyncPayload: Codable {
    var version: Int
    var uni: [String: Double]
    var bi: [String: Double]
    var snippets: [Snippet]
}

/// 个人语言模型：单字/词频 + 二元接续 + 片段记忆
final class UserModel {

    static let shared = UserModel()

    private(set) var uni: [String: Double] = [:]
    private(set) var bi: [String: Double] = [:]          // key = "上一个词\u{1}当前词"
    private(set) var snippets: [Snippet] = []
    private(set) var lastWord: String = ""

    private let defaultsKey = "pinyinboard.user.v1"
    private let queue = DispatchQueue(label: "pinyinboard.usermodel")
    private var saveScheduled = false

    private let maxUni = 4000
    private let maxBi = 6000
    private let maxSnippets = 300

    private init() {
        load()
    }

    // MARK: - 学习

    func learn(word: String, prev: String) {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, w.count <= 24 else { return }
        uni[w, default: 0] += 1
        if !prev.isEmpty, prev.count <= 24 {
            bi[prev + "\u{1}" + w, default: 0] += 1
        }
        lastWord = w
        scheduleSave()
    }

    func noteLastWord(_ w: String) {
        lastWord = w
        scheduleSave()
    }

    // MARK: - 加权

    func uniBoost(_ w: String) -> Double {
        let c = uni[w] ?? 0
        if c <= 0 { return 0 }
        if c < 2 { return 0.5 }
        return 2.2 + min(2.0, 0.8 * log10(c))
    }

    func biBoost(prev: String, _ w: String) -> Double {
        guard !prev.isEmpty else { return 0 }
        let c = bi[prev + "\u{1}" + w] ?? 0
        if c <= 0 { return 0 }
        if c < 2 { return 1.0 }
        return min(4.0, 1.8 + 0.9 * log10(c))
    }

    /// 接在 word 后面出现过的词（按次数降序）
    func continuations(_ word: String, limit: Int = 2) -> [String] {
        let prefix = word + "\u{1}"
        var hits: [(Double, String)] = []
        for (k, v) in bi where k.hasPrefix(prefix) {
            hits.append((v, String(k.dropFirst(prefix.count))))
        }
        if hits.isEmpty { return [] }
        hits.sort { $0.0 > $1.0 }
        return hits.prefix(limit).map { $0.1 }
    }

    /// 下一步联想词
    func nextWords(after word: String, limit: Int = 12) -> [String] {
        guard !word.isEmpty else { return [] }
        let prefix = word + "\u{1}"
        var hits: [(Double, String)] = []
        for (k, v) in bi where k.hasPrefix(prefix) {
            hits.append((v, String(k.dropFirst(prefix.count))))
        }
        if hits.isEmpty { return [] }
        hits.sort { $0.0 > $1.0 }
        return hits.prefix(limit).map { $0.1 }
    }

    func isLearned(_ w: String) -> Bool {
        (uni[w] ?? 0) > 0
    }

    // MARK: - 片段记忆

    static func lettersKey(_ text: String) -> String {
        var out = ""
        for ch in text.lowercased() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch) }
        }
        return out
    }

    func addSnippet(_ text: String, weight: Int = 1) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 3, t.count <= 120 else { return }
        let key = UserModel.lettersKey(t)
        guard key.count >= 2 else { return }
        if let idx = snippets.firstIndex(where: { $0.text == t }) {
            snippets[idx].count += weight
            snippets[idx].lastUsed = Date().timeIntervalSince1970
        } else {
            snippets.append(Snippet(text: t, key: key,
                                    count: weight,
                                    lastUsed: Date().timeIntervalSince1970))
            if snippets.count > maxSnippets {
                snippets.sort { $0.count > $1.count }
                snippets = Array(snippets.prefix(maxSnippets))
            }
        }
        scheduleSave()
    }

    func removeSnippet(_ text: String) {
        snippets.removeAll { $0.text == text }
        scheduleSave()
    }

    /// 命中：输入字母是片段的前缀，或包含在片段里（≥3 个字母）
    func matchedSnippets(for letters: String) -> [(Snippet, Double)] {
        guard !letters.isEmpty else { return [] }
        var out: [(Snippet, Double)] = []
        for s in snippets {
            guard !s.key.isEmpty else { continue }
            var score: Double = -1
            if s.key.hasPrefix(letters) {
                score = 40 + min(3.0, log10(Double(s.count) + 1))
            } else if letters.count >= 3 && s.key.contains(letters) {
                score = 34 + min(3.0, log10(Double(s.count) + 1))
            }
            if score > 0 { out.append((s, score)) }
        }
        out.sort { $0.1 > $1.1 }
        return out
    }

    /// 从光标前的文本里自动捞邮箱 / 电话 / 网址 / 长数字，存进片段记忆
    func learnSnippets(from context: String) {
        guard context.count >= 4 else { return }
        let tail = String(context.suffix(120))
        let patterns = [
            #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
            #"(?:https?://|www\.)[^\s，。、；：！？（）]+"#,
            #"\+?\d[\d\- ]{5,}\d"#,
            #"\d{15,18}[0-9Xx]"#
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            let ns = tail as NSString
            let matches = re.matches(in: tail, range: NSRange(location: 0, length: ns.length))
            for m in matches.suffix(2) {
                let hit = ns.substring(with: m.range)
                    .trimmingCharacters(in: CharacterSet(charactersIn: " .,，。;；"))
                if hit.count >= 4 { addSnippet(hit) }
            }
        }
    }

    // MARK: - 同步

    func snapshot() -> SyncPayload {
        SyncPayload(version: 1, uni: uni, bi: bi, snippets: snippets)
    }

    func apply(_ payload: SyncPayload) {
        uni = payload.uni
        bi = payload.bi
        snippets = payload.snippets
        saveNow()
    }

    func clearAll() {
        uni = [:]
        bi = [:]
        snippets = []
        lastWord = ""
        saveNow()
    }

    func stats() -> (words: Int, pairs: Int, snippets: Int) {
        (uni.count, bi.count, snippets.count)
    }

    // MARK: - 持久化

    /// 键盘重新出现时从共享存储拉一次（App 同步完成后能立刻生效）
    func reloadFromStore() {
        load()
    }

    private func load() {
        guard let data = SharedStore.defaults.data(forKey: defaultsKey),
              let payload = try? JSONDecoder().decode(SyncPayload.self, from: data) else {
            return
        }
        uni = payload.uni
        bi = payload.bi
        snippets = payload.snippets
        // 轻微时间衰减，让"最近常打"的权重更突出
        for (k, v) in uni { uni[k] = v >= 6 ? v * 0.97 : v }
    }

    private func scheduleSave() {
        if saveScheduled { return }
        saveScheduled = true
        queue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            self.saveNow()
        }
    }

    func saveNow() {
        pruneIfNeeded()
        let payload = snapshot()
        let defaults = SharedStore.defaults
        let key = defaultsKey
        queue.async {
            if let data = try? JSONEncoder().encode(payload) {
                defaults.set(data, forKey: key)
            }
        }
    }

    private func pruneIfNeeded() {
        if uni.count > maxUni {
            let sorted = uni.sorted { $0.value > $1.value }.prefix(maxUni)
            uni = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
        if bi.count > maxBi {
            let sorted = bi.sorted { $0.value > $1.value }.prefix(maxBi)
            bi = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
    }

    // MARK: - 剪贴板传递（没配 App Group 时用）

    func exportToPasteboard() -> String? {
        guard let data = try? JSONEncoder().encode(snapshot()) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func importFrom(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(SyncPayload.self, from: data) else {
            return false
        }
        apply(payload)
        return true
    }
}
