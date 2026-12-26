import Foundation

/// 切出来的一个音节
struct SegToken {
    let text: String
    let start: Int
    let partial: Bool     // 拼音没打完（例如 nih 的 h）
}

/// 把连续字母切成合法拼音音节，最多返回 maxPaths 种切法
final class Segmenter {

    private let lexicon: Lexicon
    private var memo: [String: [[SegToken]]] = [:]

    init(lexicon: Lexicon) {
        self.lexicon = lexicon
    }

    func paths(_ letters: String, maxPaths: Int = 8) -> [[SegToken]] {
        if letters.isEmpty { return [] }
        if let cached = memo[letters] { return cached }

        let chars = Array(letters)
        let n = chars.count
        let maxLen = max(2, lexicon.maxSyllableLength)
        var results: [[SegToken]] = []
        var path: [SegToken] = []

        func dfs(_ i: Int) {
            if results.count >= maxPaths { return }
            if i == n {
                results.append(path)
                return
            }
            var l = min(maxLen, n - i)
            while l >= 1 {
                let tok = String(chars[i..<(i + l)])
                if lexicon.isSyllable(tok) {
                    path.append(SegToken(text: tok, start: i, partial: false))
                    dfs(i + l)
                    path.removeLast()
                    if results.count >= maxPaths { return }
                }
                l -= 1
            }
            // 最后一段允许是没打完的音节
            l = min(maxLen, n - i)
            while l >= 1 {
                let tok = String(chars[i..<(i + l)])
                if i + l == n && lexicon.isSyllablePrefix(tok) {
                    path.append(SegToken(text: tok, start: i, partial: true))
                    results.append(path)
                    path.removeLast()
                    return
                }
                l -= 1
            }
        }

        dfs(0)

        if results.isEmpty {
            results = [[SegToken(text: letters, start: 0, partial: true)]]
        }
        if results.count > maxPaths {
            results = Array(results.prefix(maxPaths))
        }
        if memo.count > 80 { memo.removeAll(keepingCapacity: true) }
        memo[letters] = results
        return results
    }
}
