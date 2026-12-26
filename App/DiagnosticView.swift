import SwiftUI

/// 自检页：在 App 里跑一遍键盘真正用的引擎，把「词库条数 / 载入耗时 / 内存 / 试打结果」
/// 直接显示出来。键盘出问题时，这一页能区分是词库/引擎的毛病，还是键盘扩展自身的问题。
/// 布局：紧凑卡片式，内容排完即止，不留大片空白；跑自检的按钮收在导航栏右上角。
struct DiagnosticView: View {
    @State private var lines: [String] = []
    @State private var running = false
    @State private var version = "-"
    @State private var dictCount = "-"
    @State private var memory = "-"

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        chip(title: "版本", value: version)
                        chip(title: "词库", value: dictCount)
                        chip(title: "内存", value: memory)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        if lines.isEmpty {
                            Text(running ? "正在自检…" : "点右上角「运行」，把结果截图发我即可。")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .padding(.vertical, 4)
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 12.5, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 3)
                            if line != lines.last {
                                Divider().opacity(0.4)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground)))

                    Button(running ? "正在自检…" : "重新自检") { run() }
                        .disabled(running)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground)))
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("自检")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(running ? "…" : "运行") { run() }
                        .disabled(running)
                }
            }
        }
    }

    private func chip(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground)))
    }

    private func run() {
        running = true
        lines = []
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [String] = []
            let mem0 = Self.memoryMB()

            let t0 = Date()
            let lex = Lexicon.shared
            let dt = Date().timeIntervalSince(t0)
            out.append("词库载入 \(String(format: "%.2f", dt)) s")

            let engine = CandidateEngine(lexicon: lex, user: UserModel.shared)
            for q in ["w", "wd", "wm", "wdc", "nhma", "jttq"] {
                let t = Date()
                let c = engine.candidates(raw: q, prev: "", limit: 8)
                let ms = Date().timeIntervalSince(t) * 1000
                let words = c.prefix(4).map { $0.text }.joined(separator: "/")
                out.append("\(q) → \(words.isEmpty ? "(空)" : words)  \(String(format: "%.1f", ms))ms")
            }
            let mem1 = Self.memoryMB()
            out.append("内存 \(mem0) → \(mem1) MB")
            let count = "\(lex.entryCount)"
            let v = Self.versionText()

            DispatchQueue.main.async {
                lines = out
                dictCount = count
                memory = "\(mem1)M"
                version = v
                running = false
            }
        }
    }

    /// 版本号：来自 Info.plist 一处（MARKETING_VERSION + CURRENT_PROJECT_VERSION）
    private static func versionText() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let v = info["CFBundleShortVersionString"] as? String ?? "?"
        let b = info["CFBundleVersion"] as? String ?? "?"
        return "\(v)(\(b))"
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
