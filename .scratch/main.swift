import Foundation

let args = CommandLine.arguments
let raw = args.count > 1 ? args[1] : "xianyue"
let prev = args.count > 2 ? args[2] : ""
let eng = CandidateEngine(lexicon: Lexicon.shared, user: UserModel.shared)
let cands = eng.candidates(raw: raw, prev: prev, limit: 20)
print("query=\(raw) prev=\(prev) entries=\(Lexicon.shared.entryCount)")
for (i, c) in cands.enumerated() {
    print("\(i)\t\(c.text)\t\(String(format: "%.2f", c.score))\tkind=\(c.kind)")
}
