import Foundation

/// 步骤面包屑：键盘每做一步就记一笔（写在本扩展自己的 UserDefaults 里）。
/// 目的是——万一扩展被系统杀掉，重开后能告诉用户/开发者"上次死在哪一步"。
/// 这比自己猜崩溃原因快得多。
enum StageLog {

    private static let key = "pinyinboard.kbd.stages.v1"
    private static let cleanKey = "pinyinboard.kbd.clean.v1"
    private static let lock = NSLock()

    /// 记一步。label 要短（会显示在候选栏里）
    static func mark(_ label: String) {
        lock.lock(); defer { lock.unlock() }
        let d = UserDefaults.standard
        var arr = d.stringArray(forKey: key) ?? []
        arr.append(label)
        if arr.count > 30 { arr.removeFirst(arr.count - 30) }
        d.set(arr, forKey: key)
        d.set(false, forKey: cleanKey)
    }

    /// 正常退场（系统切走键盘时会调用）
    static func markCleanExit() {
        lock.lock(); defer { lock.unlock() }
        let d = UserDefaults.standard
        var arr = d.stringArray(forKey: key) ?? []
        arr.append("bye")
        if arr.count > 30 { arr.removeFirst(arr.count - 30) }
        d.set(arr, forKey: key)
        d.set(true, forKey: cleanKey)
        d.synchronize()
    }

    /// 上次是否异常结束；异常时返回最后几步（便于排查）
    static func crashTail() -> String? {
        let d = UserDefaults.standard
        guard d.bool(forKey: "pinyinboard.kbd.clean.v1") == false,
              let arr = d.stringArray(forKey: key), arr.count >= 2 else { return nil }
        let tail = arr.suffix(5).joined(separator: " › ")
        return tail
    }

    /// 清掉历史（看过一次不再重复提示）
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        let d = UserDefaults.standard
        d.set([String](), forKey: key)
        d.set(true, forKey: cleanKey)
    }
}
