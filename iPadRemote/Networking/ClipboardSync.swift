import UIKit

/// 剪貼簿同步（iPad 端）：讀寫 iPad 剪貼簿，並記住哪些內容已經同步過
final class ClipboardSync {
    private let pasteboard: UIPasteboard
    private let readQueue = DispatchQueue(label: "ipadremote.clipboard", qos: .userInitiated)
    private let changeKey: String
    /// 最近同步過的文字（任一方向），避免同樣的內容來回傳送
    private var lastText: String?

    /// 已處理過的版本。存起來，重新連線或重開 App 時不會為了同一份內容再詢問一次
    private var lastChange: Int? {
        get { UserDefaults.standard.object(forKey: changeKey) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: changeKey) }
    }

    init(pasteboard: UIPasteboard = .general) {
        self.pasteboard = pasteboard
        changeKey = "clipboardChange.\(pasteboard.name.rawValue)"
    }

    /// 有新拷貝的文字時讀出來（主執行緒呼叫與回報）。沒有變更就不讀，不會觸發系統的「允許貼上」詢問
    func readIfChanged(_ completion: @escaping (String) -> Void) {
        let change = pasteboard.changeCount
        guard change != lastChange else { return }
        lastChange = change
        guard pasteboard.hasStrings else { return }
        // 系統詢問時會等使用者回答；放在背景讀，心跳才不會停掉而被當成斷線
        readQueue.async { [weak self, pasteboard] in
            let text = pasteboard.string
            DispatchQueue.main.async {
                guard let self, let text, !text.isEmpty, text != self.lastText else { return }
                self.lastText = text
                completion(text)
            }
        }
    }

    /// 放進 Mac 拷貝的文字（只留在這台 iPad，不經「通用剪貼板」再傳回 Mac）
    func write(_ text: String) {
        pasteboard.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        lastChange = pasteboard.changeCount
        lastText = text
    }
}
