import Foundation

let engine = CandidateEngine(lexicon: Lexicon.shared, user: UserModel.shared)
let args = Array(CommandLine.arguments.dropFirst())
let queries = args.isEmpty ? ["nh","nih","nihao","xianyue","wdc","jttq","woyao","zhongguoren","woyaochifan","ah","nbny","w","nbn"] : args
for query in queries {
    let t0 = Date()
    let list = engine.candidates(raw: query, prev: "", limit: 12)
    let ms = Date().timeIntervalSince(t0) * 1000
    let shown = list.prefix(10).map { c -> String in
        let tail = c.rest.isEmpty ? "" : "+\(c.rest)"
        return String(format: "%@%@(%.2f)", c.text, tail, c.score)
    }
    print(String(format: "%-12@ %5.1fms  %@", query as NSString, ms, shown.joined(separator: " | ")))
}
