import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            GuideView()
                .tabItem { Label("使用说明", systemImage: "keyboard") }
            VoiceInputView()
                .tabItem { Label("语音输入", systemImage: "mic.fill") }
            SyncView()
                .tabItem { Label("同步", systemImage: "qrcode.viewfinder") }
            DiagnosticView()
                .tabItem { Label("自检", systemImage: "stethoscope") }
        }
    }
}

struct GuideView: View {
    private var groupReady: Bool {
        SharedStore.defaults !== UserDefaults.standard
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button {
                        if let url = URL(string: "App-Prefs:root=General&path=Keyboard/KEYBOARDS") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("一键跳到键盘设置", systemImage: "gearshape")
                    }
                }

                Section("第一次使用") {
                    StepRow(index: 1, text: "打开「设置 → 通用 → 键盘 → 键盘 → 添加新键盘」，选择「不正经输入法」")
                    StepRow(index: 2, text: "再点进「不正经输入法」，打开「允许完全访问」（同步、剪贴板导入需要它）")
                    StepRow(index: 3, text: "在任意输入框长按地球键，切到「不正经输入法」")
                }

                Section("怎么用") {
                    Text("· 26 键全拼：敲字母，候选栏实时出字，点一下或按空格上屏")
                    Text("· 越用越准：选过的词会往前排；「我的」用多了，「我们」自然就靠后")
                    Text("· 一步联想：打完「我的」时会把常接的「我的车」直接放进候选第一位")
                    Text("· 片段记忆：邮箱、电话、地址输一次并回车，下次打前几个字母就出现在候选里，一点上屏")
                    Text("· 候选长按 = 存为常用片段；★ = 常用片段管理")
                    Text("· 语音：在「语音输入」页说一句话，自动去掉「嗯/那个/就是说」和重复，点「复制并上屏」，回键盘点 🎤 一键打进去")
                }

                Section("和苹果自带键盘共存") {
                    Text("· 不替换、不覆盖苹果自带键盘：它只是「多出来的一个第三方键盘」，列表里叫「不正经输入法（第三方）」，苹果那个还叫「拼音 - 简体中文」")
                    Text("· 长按地球键切换；想只用苹果键盘时，长按地球键选「拼音」即可，不用删掉我们")
                    Text("· 真删掉了：设置 → 通用 → 键盘 → 键盘 → 左滑删除「不正经输入法」；如果切不回中文，去「添加新键盘 → 简体中文 → 拼音」把苹果拼音重新加一遍")
                }

                Section("同步") {
                    Text(groupReady
                         ? "已启用 App Group，扫码同步后键盘会直接读到新词库。"
                         : "当前没启用 App Group：扫码同步后，请点「复制词库到剪贴板」，再到键盘里点 ★ →「从剪贴板导入」。")
                    Text("Windows 端运行同目录的 sync_server.py，会显示二维码；手机在这里扫码即可把词库推过去，并把两边合并后的词库拉回来。")
                }
            }
            .navigationTitle("不正经输入法")
        }
    }
}

struct StepRow: View {
    let index: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.footnote.bold())
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(text).font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}

struct SyncView: View {
    @State private var scanning = false
    @State private var manualURL = ""
    @State private var status = "等待扫码…"
    @State private var busy = false
    @State private var stats = UserModel.shared.stats()

    var body: some View {
        NavigationView {
            List {
                Section("本机已学") {
                    Text("词 \(stats.words) · 接续 \(stats.pairs) · 片段 \(stats.snippets)")
                        .font(.subheadline)
                }

                Section("扫码同步") {
                    Button {
                        scanning = true
                    } label: {
                        Label("扫描电脑上的二维码", systemImage: "qrcode.viewfinder")
                    }
                    .disabled(busy)

                    Text(status)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section("或者手动填地址") {
                    TextField("http://192.168.1.8:8765/pair?k=ABC123", text: $manualURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("用这个地址同步") {
                        startSync(with: manualURL)
                    }
                    .disabled(busy || manualURL.isEmpty)
                }

                Section("没网也能传") {
                    Button {
                        copyToPasteboard()
                    } label: {
                        Label("复制词库到剪贴板", systemImage: "doc.on.doc")
                    }
                    Button {
                        importFromPasteboard()
                    } label: {
                        Label("从剪贴板导入词库", systemImage: "square.and.arrow.down")
                    }
                }
            }
            .navigationTitle("同步")
            .sheet(isPresented: $scanning) {
                QRScannerView { code in
                    scanning = false
                    manualURL = code
                    startSync(with: code)
                }
            }
        }
    }

    private func startSync(with raw: String) {
        guard let endpoint = SyncEndpoint(raw: raw) else {
            status = "二维码/地址格式不对，应形如 http://IP:8765/pair?k=口令"
            return
        }
        busy = true
        status = "正在同步…"
        SyncClient.sync(endpoint: endpoint, payload: UserModel.shared.snapshot()) { result in
            busy = false
            switch result {
            case .success(let merged):
                UserModel.shared.apply(merged)
                stats = UserModel.shared.stats()
                status = "同步完成：词 \(merged.uni.count) · 接续 \(merged.bi.count) · 片段 \(merged.snippets.count)"
            case .failure(let err):
                status = "同步失败：\(err.localizedDescription)"
            }
        }
    }

    private func copyToPasteboard() {
        if let json = UserModel.shared.exportToPasteboard() {
            UIPasteboard.general.string = json
            status = "已复制，去键盘里点 ★ →「从剪贴板导入」"
        } else {
            status = "复制失败"
        }
    }

    private func importFromPasteboard() {
        guard let s = UIPasteboard.general.string, UserModel.shared.importFrom(s) else {
            status = "剪贴板里没有可用的词库数据"
            return
        }
        stats = UserModel.shared.stats()
        status = "导入成功：词 \(stats.words) · 片段 \(stats.snippets)"
    }
}
