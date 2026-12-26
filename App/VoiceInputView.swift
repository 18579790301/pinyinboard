import SwiftUI
import Speech
import AVFoundation

/// 语音输入：点一下开始录音，再点一下结束并转成文字，然后自动清洗（去口头语、去重复）。
/// 说明：iOS 的系统限制是「键盘扩展不能使用麦克风」，所以录音必须在本 App 里做，
/// 洗完的结果放进剪贴板，回到键盘点 🎤 一键上屏。
@MainActor
final class SpeechCapture: ObservableObject {

    @Published var transcript = ""
    @Published var cleaned = ""
    @Published var isRecording = false
    @Published var status = "点一下开始说话，再点一下结束"
    @Published var busy = false

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let engine = AVAudioEngine()

    var hasResult: Bool { !cleaned.isEmpty }

    func toggle() {
        if isRecording {
            stopRecording()
        } else {
            prepareAndStart()
        }
    }

    // MARK: - 权限

    private func prepareAndStart() {
        busy = true
        status = "正在准备麦克风…"
        SFSpeechRecognizer.requestAuthorization { state in
            Task { @MainActor in
                guard state == .authorized else {
                    self.busy = false
                    self.status = "没有语音识别权限：设置 → 不正经输入法 → 打开「语音识别」"
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    Task { @MainActor in
                        self.busy = false
                        guard granted else {
                            self.status = "没有麦克风权限：设置 → 不正经输入法 → 打开「麦克风」"
                            return
                        }
                        self.startRecording()
                    }
                }
            }
        }
    }

    // MARK: - 录音

    private func startRecording() {
        guard let recognizer, recognizer.isAvailable else {
            status = "语音识别暂不可用（需要联网或用系统自带识别）"
            return
        }
        stopEngine()

        transcript = ""
        cleaned = ""

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            status = "麦克风被占用：\(error.localizedDescription)"
            return
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        request = req

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            status = "录音启动失败：\(error.localizedDescription)"
            stopEngine()
            return
        }

        task = recognizer.recognitionTask(with: req) { result, error in
            Task { @MainActor in
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                }
                if error != nil || (result?.isFinal ?? false) {
                    self.finishUp()
                }
            }
        }

        isRecording = true
        status = "正在听…（再点一下结束）"
    }

    private func stopRecording() {
        isRecording = false
        status = "正在整理…"
        request?.endAudio()
        stopEngine()
        // 识别任务会在给出最终结果后回调 finishUp()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self.finishUp()
        }
    }

    private func stopEngine() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func finishUp() {
        if isRecording { isRecording = false }
        task?.cancel()
        task = nil
        request = nil
        stopEngine()

        let raw = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            status = "没听清，再说一次？"
            return
        }
        cleaned = SpeechCleaner.clean(raw)
        status = "已整理好，点「复制并上屏」"
    }

    // MARK: - 输出

    func copyToPasteboard() {
        guard !cleaned.isEmpty else { return }
        UIPasteboard.general.string = cleaned
        status = "已复制。切回键盘点 🎤 就能上屏"
    }

    func reClean() {
        let raw = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        cleaned = SpeechCleaner.clean(raw)
        status = "已重新整理"
    }

    func reset() {
        transcript = ""
        cleaned = ""
        status = "点一下开始说话，再点一下结束"
    }
}

struct VoiceInputView: View {
    @StateObject private var capture = SpeechCapture()

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    Button {
                        capture.toggle()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(capture.isRecording ? Color.red : Color.accentColor)
                                .frame(width: 120, height: 120)
                                .shadow(radius: capture.isRecording ? 12 : 4)
                            Image(systemName: capture.isRecording ? "stop.fill" : "mic.fill")
                                .font(.system(size: 44, weight: .semibold))
                                .foregroundColor(.white)
                        }
                    }
                    .buttonStyle(.plain)

                    Text(capture.status)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)

                    if !capture.transcript.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("听到的原话").font(.caption).foregroundColor(.secondary)
                            Text(capture.transcript)
                                .font(.subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
                    }

                    if capture.hasResult {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("整理后（去口头语、去重复）").font(.caption).foregroundColor(.secondary)
                            TextEditor(text: $capture.cleaned)
                                .font(.body)
                                .frame(minHeight: 110)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
                        }

                        Button {
                            capture.copyToPasteboard()
                        } label: {
                            Label("复制并上屏", systemImage: "doc.on.clipboard")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        HStack(spacing: 12) {
                            Button("重新整理") { capture.reClean() }
                                .buttonStyle(.bordered)
                            Button("清空") { capture.reset() }
                                .buttonStyle(.bordered)
                        }
                    }

                    Text("用法：在这里说完 → 「复制并上屏」→ 切到任意输入框的不正经输入法 → 点 🎤，文字直接打进去。\n（iOS 不允许键盘扩展直接用麦克风，所以录音放在这个 App 里。）")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 8)
                }
                .padding()
            }
            .navigationTitle("语音输入")
        }
    }
}
