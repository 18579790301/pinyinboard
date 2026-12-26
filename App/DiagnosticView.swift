import SwiftUI

/// 自检页：在 App 里跑一遍键盘真正用的引擎，把「词库条数 / 载入耗时 / 内存 / 试打结果」
/// 直接显示出来。键盘出问题时，这一页能区分是词库/引擎的毛病，还是键盘扩展自身的问题。
struct DiagnosticView: View {
    @State private var lines: [String] = []
    @State private var running = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    if lines.isEmpty {
                        Text("点下面的按钮跑一次自检。把结果截图发给助手（我）即可。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.footnote, design: .monospaced))
                    }
                }

                Section {
                    Button(running ? "正在自检…" : "运行自检") {
                        run()
                    }
                    .disabled(running)
                }
            }
            .navigationTitle("自检")
        }
    }

    private func run() {
        running = true
        lines = []
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [String] = []
            out.append("版本 \(Self.versionText())")
            out.append("内存(启动) \(Self.memoryMB()) MB")

            let t0 = Date()
            let lex = Lexicon.shared
            let dt = Date().timeIntervalSince(t0)
            out.append("词库 \(lex.entryCount) 条，载入 \(String(format: "%.2f", dt)) s")
            out.append("内存(载入后) \(Self.memoryMB()) MB")

            let engine = CandidateEngine(lexicon: lex, user: UserModel.shared)
            for q in ["w", "wd", "wm", "wdc", "nhma", "jttq"] {
                let t = Date()
                let c = engine.candidates(raw: q, prev: "", limit: 8)
                let ms = Date().timeIntervalSince(t) * 1000
                let words = c.prefix(4).map { $0.text }.joined(separator: "/")
                out.append("\(q) → \(words.isEmpty ? "(空)" : words)  \(String(format: "%.1f", ms))ms")
            }
            out.append("内存(试打后) \(Self.memoryMB()) MB")

            DispatchQueue.main.async {
                lines = out
                running = false
            }
        }
    }

    /// 版本号：来自 Info.plist 一处（MARKETING_VERSION + CURRENT_PROJECT_VERSION）
    private static func versionText() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let v = info["CFBundleShortVersionString"] as? String ?? "?"
        let b = info["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// 当前进程占用的物理内存（MB）
    private static func memoryMB() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Int(info.resident_size / 1024 / 1024)
    }
}
