import UIKit

final class KeyboardViewController: UIInputViewController,
                                   KeyboardViewDelegate,
                                   CandidateBarDelegate,
                                   SnippetPanelDelegate,
                                   SymbolPanelDelegate,
                                   UIInputViewAudioFeedback {

    private let candidateBar = CandidateBar()
    private let keyboardView = KeyboardView()
    private let snippetPanel = SnippetPanel()
    private let symbolPanel = SymbolPanel()

    private lazy var engine = CandidateEngine(lexicon: Lexicon.shared, user: UserModel.shared)
    private let user = UserModel.shared

    private var buffer = ""
    private var candidates: [Candidate] = []
    private var lastCommitted = ""
    private var pendingScan = false

    var enableInputClicksWhenVisible: Bool { true }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        StageLog.mark("boot")
        view.backgroundColor = Theme.background

        candidateBar.delegate = self
        keyboardView.delegate = self
        snippetPanel.delegate = self
        snippetPanel.isHidden = true
        symbolPanel.delegate = self
        symbolPanel.isHidden = true

        for v in [candidateBar, keyboardView, snippetPanel, symbolPanel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        let height = view.heightAnchor.constraint(equalToConstant: Theme.keyboardHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true

        NSLayoutConstraint.activate([
            candidateBar.topAnchor.constraint(equalTo: view.topAnchor),
            candidateBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            candidateBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            candidateBar.heightAnchor.constraint(equalToConstant: Theme.barHeight),

            keyboardView.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            snippetPanel.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            snippetPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            snippetPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            snippetPanel.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            symbolPanel.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            symbolPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            symbolPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            symbolPanel.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        warmUpLexicon()
        updateCandidates()
        StageLog.mark("ready")
    }

    /// 词库在后台线程一次载入，避免第一次按键才建索引（那会在主线程花几百毫秒，
    /// 有机率被系统判定卡死而杀掉键盘）。载入成功后候选栏短暂显示条数，便于确认。
    /// 顺便把"上次异常中断在哪一步"显示出来（看一次就清）。
    private func warmUpLexicon() {
        candidateBar.update(composing: "词库载入中…", candidates: [], prediction: false)
        DispatchQueue.global(qos: .userInitiated).async {
            let lex = Lexicon.shared
            let n = lex.entryCount
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let crashTail = StageLog.crashTail()
                StageLog.clear()
                let msg: String
                if let crashTail {
                    msg = "上次中断：" + String(crashTail.prefix(52))
                } else {
                    msg = "词库 \(n) 条 ✓"
                }
                self.candidateBar.update(composing: msg, candidates: [], prediction: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                    self?.updateCandidates()
                }
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        StageLog.markCleanExit()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        user.reloadFromStore()
        updateCandidates()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        let appearance = textDocumentProxy.keyboardAppearance ?? .default
        view.overrideUserInterfaceStyle = appearance == .dark ? .dark : .light
    }

    // MARK: - 候选

    private func updateCandidates() {
        if snippetPanel.isHidden == false || symbolPanel.isHidden == false { return }

        if buffer.isEmpty {
            let preds = user.nextWords(after: lastCommitted, limit: 8)
            candidates = preds.map { Candidate(text: $0, score: 0, kind: 1) }
            candidateBar.update(composing: "", candidates: candidates, prediction: !preds.isEmpty)
            return
        }

        var list: [Candidate]
        if keyboardView.latinMode {
            let letters = CandidateEngine.letters(buffer)
            var items: [Candidate] = []
            for (sn, score) in user.matchedSnippets(for: letters) {
                items.append(Candidate(text: sn.text, score: score, kind: 2))
            }
            items.append(Candidate(text: buffer, score: 10, kind: 3))
            list = items
        } else {
            list = engine.candidates(raw: buffer, prev: lastCommitted, limit: 40)
        }
        candidates = list
        StageLog.mark("cand" + String(list.count))
        candidateBar.update(composing: buffer, candidates: Array(list.prefix(20)), prediction: false)
    }

    // MARK: - 按键

    func keyboardView(_ view: KeyboardView, didTapKey id: String) {
        StageLog.mark("k:" + id)
        autoreleasepool {
            if enableInputClicksWhenVisible { UIDevice.current.playInputClick() }
            handleTap(id)
        }
    }

    private func handleTap(_ id: String) {
        switch id {
        case "shift":
            keyboardView.shiftOn.toggle()
        case "delete":
            handleDelete()
        case "space":
            handleSpace()
        case "return":
            handleReturn()
        case "numbers":
            keyboardView.numberMode = true
        case "letters":
            keyboardView.numberMode = false
        case "globe":
            handleGlobe()
        case "mode":
            keyboardView.latinMode.toggle()
            updateCandidates()
        case "voice":
            handleVoice()
        case "comma":
            commitBufferAsIs()
            textDocumentProxy.insertText("，")
            afterInsert("，")
        case "period":
            commitBufferAsIs()
            textDocumentProxy.insertText("。")
            afterInsert("。")
        default:
            handleCharacter(id)
        }
    }

    private func handleCharacter(_ ch: String) {
        guard ch.count == 1, let c = ch.first else { return }

        if keyboardView.numberMode || !c.isLetter {
            // 符号：先把还没上屏的字母落下去，再插入符号，这样邮箱能连续拼出来
            commitBufferAsIs()
            textDocumentProxy.insertText(ch)
            afterInsert(ch)
            return
        }

        var letter = String(c)
        if keyboardView.shiftOn {
            letter = letter.uppercased()
            keyboardView.shiftOn = false
        } else {
            letter = letter.lowercased()
        }

        if buffer.count >= 24 {
            commitBufferAsIs()
            textDocumentProxy.insertText(letter)
            afterInsert(letter)
            return
        }
        buffer += letter
        refreshMarkedText()
        updateCandidates()
    }


    // MARK: - 拼音回显（标记文本）

    /// 正在打的拼音要显示在输入框里（就是系统输入法那种"打在框里还没变汉字"的样子），
    /// 否则用户根本看不见自己按了什么。
    private func refreshMarkedText() {
        let proxy = textDocumentProxy
        if buffer.isEmpty {
            proxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        } else {
            let n = buffer.utf16.count
            proxy.setMarkedText(buffer, selectedRange: NSRange(location: n, length: 0))
        }
    }

    /// 上屏前先把标记文本收回，避免字母重复落在输入框里
    private func clearMarkedText() {
        textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
    }

    private func handleDelete() {
        if !buffer.isEmpty {
            buffer.removeLast()
            refreshMarkedText()
            updateCandidates()
            return
        }
        textDocumentProxy.deleteBackward()
        lastCommitted = ""
        updateCandidates()
    }

    private func handleSpace() {
        if buffer.isEmpty {
            textDocumentProxy.insertText(" ")
            lastCommitted = ""
            updateCandidates()
            return
        }
        if let first = candidates.first {
            commit(first.text, kind: first.kind)
        } else {
            commit(buffer, kind: 3)
        }
    }

    private func handleReturn() {
        if !buffer.isEmpty {
            if let first = candidates.first {
                commitSilently(first.text, kind: first.kind)
            } else {
                commitSilently(buffer, kind: 3)
            }
            buffer = ""
        }
        textDocumentProxy.insertText("\n")
        lastCommitted = ""
        updateCandidates()
        scheduleSnippetScan()
    }

    private func handleGlobe() {
        if needsInputModeSwitchKey {
            advanceToNextInputMode()
        }
    }

    // MARK: - 上屏

    private func commit(_ text: String, kind: Int) {
        commitSilently(text, kind: kind)
        buffer = ""
        afterInsert(text, kind: kind)
    }

    private func commitSilently(_ text: String, kind: Int) {
        clearMarkedText()
        textDocumentProxy.insertText(text)
        if kind == 2 {
            lastCommitted = ""
        } else {
            user.learn(word: text, prev: lastCommitted)
            lastCommitted = text
        }
    }

    /// 把当前拼音原样上屏（切换符号/标点时用）；拼音没选字就打断，不计入学习
    /// 🎤：把 App 里「语音输入」整理好的文字（在剪贴板里）一键上屏
    private func handleVoice() {
        commitBufferAsIs()
        guard hasFullAccess else {
            candidateBar.update(composing: "需开启完全访问", candidates: [], prediction: false)
            return
        }
        let text = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            candidateBar.update(composing: "先在本App语音输入并复制", candidates: [], prediction: false)
            return
        }
        textDocumentProxy.insertText(text)
        afterInsert(text)
    }

    private func commitBufferAsIs() {
        guard !buffer.isEmpty else { return }
        clearMarkedText()
        textDocumentProxy.insertText(buffer)
        lastCommitted = ""
        buffer = ""
    }

    private func afterInsert(_ text: String, kind: Int = 0) {
        _ = text
        _ = kind
        updateCandidates()
        scheduleSnippetScan()
    }

    private func scheduleSnippetScan() {
        guard !pendingScan else { return }
        pendingScan = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.pendingScan = false
            if let ctx = self.textDocumentProxy.documentContextBeforeInput {
                self.user.learnSnippets(from: ctx)
            }
        }
    }

    // MARK: - 候选点击 / 联想

    func candidateBar(_ bar: CandidateBar, didSelect index: Int) {
        guard index < candidates.count else { return }
        let cand = candidates[index]
        UIDevice.current.playInputClick()
        if buffer.isEmpty {
            // 联想词
            textDocumentProxy.insertText(cand.text)
            user.learn(word: cand.text, prev: lastCommitted)
            lastCommitted = cand.text
            updateCandidates()
            scheduleSnippetScan()
        } else if !cand.rest.isEmpty {
            // 词打完了、后面还多打了几个字母：先把词上屏，尾巴继续拼（nihao w → 你好 + w）
            commit(cand.text, kind: cand.kind)
            buffer = cand.rest
            refreshMarkedText()
            updateCandidates()
        } else {
            commit(cand.text, kind: cand.kind)
        }
    }

    func candidateBarDidTapStar(_ bar: CandidateBar) {
        showSnippets(true)
    }

    func candidateBarDidTapSymbol(_ bar: CandidateBar) {
        showSymbols(true)
    }

    private func showSnippets(_ show: Bool) {
        if show {
            snippetPanel.reload()
            symbolPanel.isHidden = true
        }
        snippetPanel.isHidden = !show
        keyboardView.isHidden = show
        if !show { updateCandidates() }
    }

    // MARK: - 标点面板

    private func showSymbols(_ show: Bool) {
        if show { snippetPanel.isHidden = true }
        symbolPanel.isHidden = !show
        keyboardView.isHidden = show
        if !show { updateCandidates() }
    }

    func symbolPanel(_ panel: SymbolPanel, didTap symbol: String) {
        commitBufferAsIs()
        textDocumentProxy.insertText(symbol)
        afterInsert(symbol)
    }

    func symbolPanelDidTapClose(_ panel: SymbolPanel) {
        showSymbols(false)
    }

    // MARK: - 片段面板

    func snippetPanel(_ panel: SnippetPanel, didSelect text: String) {
        buffer = ""
        textDocumentProxy.insertText(text)
        lastCommitted = ""
        showSnippets(false)
        scheduleSnippetScan()
    }

    func snippetPanelDidTapClose(_ panel: SnippetPanel) {
        showSnippets(false)
    }

    func snippetPanelDidTapClearLearning(_ panel: SnippetPanel) {
        user.clearAll()
        lastCommitted = ""
        panel.reload()
    }

    func snippetPanelDidTapImport(_ panel: SnippetPanel) {
        guard hasFullAccess else {
            panel.reload()
            return
        }
        if let s = UIPasteboard.general.string, user.importFrom(s) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        panel.reload()
    }
}
