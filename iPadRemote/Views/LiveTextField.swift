import SwiftUI
import UIKit
import GameController

/// 文字輸入框，支援 iPad 上任何輸入法（注音、倉頡、拼音、日文…）
///
/// 即時模式：每確定一個字（選字完成）就立刻送到 Mac；刪除也會同步送出 ⌫
/// 整段模式：打完整段按「傳送」或 Return 再一次送出
struct LiveTextField: UIViewRepresentable {
    var placeholder: String
    var liveMode: Bool
    /// 數值改變時清空輸入框（例如按了工具列的 ⌫ / 快捷鍵後，避免與 Mac 端文字不同步）
    var resetToken: Int = 0
    @Binding var isFocused: Bool
    /// Mac 目前的輸入法 ID：iPad 會開啟對應的軟體鍵盤（例如注音）
    var macInputSourceID: String? = nil
    /// 使用者在 iPad 鍵盤上換了鍵盤（語言, 識別字串）
    var onKeyboardChanged: (String, String) -> Void = { _, _ in }
    var onInsert: (String) -> Void
    var onDelete: (Int) -> Void
    /// 文字（整段模式）與按下 Return 時按住的修飾鍵（Shift + Return 換行用）
    var onReturn: (String, Modifiers) -> Void
    /// 直送模式（遠端畫面注音直打）：非文字按鍵（方向鍵、Esc、Tab、⌘ 組合）送到 Mac，中/英鍵切換 Mac 輸入法
    var directMode: Bool = false
    var onRawKey: (UInt16, Modifiers) -> Void = { _, _ in }
    var onToggleInputSource: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> BackspaceAwareTextField {
        let field = BackspaceAwareTextField()
        field.directMode = directMode
        field.onRawKey = onRawKey
        field.onToggleInputSource = onToggleInputSource
        field.placeholder = placeholder
        field.accessibilityIdentifier = "remoteTextField"
        field.font = .preferredFont(forTextStyle: .body)
        field.borderStyle = .none
        field.returnKeyType = .send
        // 這裡常會輸入 Mac 的密碼：關閉拼字檢查與預測，鍵盤不會學習或建議打過的字
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.inlinePredictionType = .no
        field.smartInsertDeleteType = .no
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        field.onEmptyBackspace = { [weak coordinator = context.coordinator] in
            guard let coordinator, coordinator.parent.liveMode else { return }
            coordinator.parent.onDelete(1)
        }
        return field
    }

    func updateUIView(_ field: BackspaceAwareTextField, context: Context) {
        let wasLive = context.coordinator.parent.liveMode
        let oldToken = context.coordinator.parent.resetToken
        context.coordinator.parent = self
        field.macInputSourceID = macInputSourceID
        field.onKeyboardChanged = onKeyboardChanged
        field.directMode = directMode
        field.onRawKey = onRawKey
        field.onToggleInputSource = onToggleInputSource
        if wasLive != liveMode || oldToken != resetToken {
            context.coordinator.committed = ""
            field.text = ""
        }
        if isFocused && !field.isFirstResponder {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        } else if !isFocused && field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LiveTextField
        var committed = ""
        /// 上一次檢查時輸入法是否在組字；用來辨識「選字確認」
        private var wasComposing = false
        /// 最近一次由組字確定成文字的時間（實體鍵盤按 Return 選字時，系統可能接著再送一次 Return）
        private var lastCompositionCommit: CFTimeInterval = 0

        init(_ parent: LiveTextField) { self.parent = parent }

        @objc func editingChanged(_ field: UITextField) {
            syncCommittedText(field)
            // 中文輸入法按空白鍵選字時，常是先替換候選字（此時仍標記為組字中），
            // 之後才結束組字，而結束組字不一定再觸發 editingChanged。下一輪再檢查一次。
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field else { return }
                self.syncCommittedText(field)
            }
        }

        /// 結束組字（unmarkText）時一定會觸發選取範圍變更
        func textFieldDidChangeSelection(_ field: UITextField) {
            syncCommittedText(field)
        }

        /// 直送模式：目前顯示在 Mac 上的組字文字（注音）。組字改變時先刪掉舊的，再貼上新的，讓 Mac 上看得到注音
        private var mirrored = ""

        private func mirrorComposition(_ field: UITextField) {
            guard parent.directMode else { return }
            var marked = ""
            if let range = field.markedTextRange, !range.isEmpty, let text = field.text(in: range) {
                marked = text
            }
            guard marked != mirrored else { return }
            if !mirrored.isEmpty { parent.onDelete(mirrored.count) }
            if !marked.isEmpty { parent.onInsert(marked) }
            mirrored = marked
        }

        /// 把「已確定」的文字與上次送出的內容比對，只送出差異；重複呼叫不會重複送出
        private func syncCommittedText(_ field: UITextField) {
            guard parent.liveMode else { return }
            mirrorComposition(field)
            // 輸入法仍在組字（有底線的候選文字）時不送出；空的標記範圍視為已確定
            if let marked = field.markedTextRange, !marked.isEmpty {
                wasComposing = true
                return
            }
            if wasComposing {
                wasComposing = false
                lastCompositionCommit = CACurrentMediaTime()
            }
            let current = field.text ?? ""
            guard current != committed else { return }
            let old = Array(committed)
            let new = Array(current)
            var prefix = 0
            while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
            let deletions = old.count - prefix
            if deletions > 0 { parent.onDelete(deletions) }
            let inserted = String(new[prefix...])
            if !inserted.isEmpty { parent.onInsert(inserted) }
            committed = current
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            let composing = field.markedTextRange.map { !$0.isEmpty } ?? false
            let justCommitted = CACurrentMediaTime() - lastCompositionCommit < 0.25
            // 組字中按 Return（注音「選定」）是確認候選字，不是換行：先確定文字並送出，不清空也不送 ↩
            if composing {
                field.unmarkText()
                syncCommittedText(field)
                return false
            }
            // 輸入法剛用同一個 Return 確定了候選字：這次 Return 只算選字，不送 ↩、不清空輸入框
            if justCommitted {
                syncCommittedText(field)
                lastCompositionCommit = 0
                return false
            }
            // 注音等輸入法會吃掉帶 Shift 的 Return，所以直接向硬體鍵盤讀取 Shift 是否按住
            let modifiers = Self.heldShiftModifiers()
            if parent.liveMode {
                parent.onReturn("", modifiers)
            } else if let text = field.text, !text.isEmpty {
                parent.onReturn(text, modifiers)
            }
            committed = ""
            field.text = ""
            return false
        }

        /// 目前實體鍵盤的 Shift 是否按住（GameController 直接讀硬體狀態，不經過輸入法）
        static func heldShiftModifiers() -> Modifiers {
            guard let input = GCKeyboard.coalesced?.keyboardInput else { return [] }
            let shift = input.button(forKeyCode: .leftShift)?.isPressed == true
                || input.button(forKeyCode: .rightShift)?.isPressed == true
            return shift ? [.shift] : []
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.isFocused { DispatchQueue.main.async { self.parent.isFocused = true } }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.isFocused { DispatchQueue.main.async { self.parent.isFocused = false } }
        }
    }
}

final class BackspaceAwareTextField: UITextField {
    var onEmptyBackspace: (() -> Void)?

    /// Mac 切換輸入法時，iPad 的鍵盤跟著換（只在 Mac 那邊真的換了才動，使用者在 iPad 上自己按地球鍵切換的不會被蓋掉）
    var macInputSourceID: String? {
        didSet {
            guard macInputSourceID != oldValue else { return }
            preferredMode = KeyboardMatching.inputMode(forMacSource: macInputSourceID)
            if isFirstResponder, preferredMode != nil, preferredMode != systemInputMode { reloadKeyboardForMacSource() }
        }
    }
    private var preferredMode: UITextInputMode?
    var onKeyboardChanged: (String, String) -> Void = { _, _ in }
    private var modeObserver: NSObjectProtocol?

    override var textInputMode: UITextInputMode? {
        preferredMode ?? super.textInputMode
    }

    /// iPad 目前實際使用的鍵盤（不經過上面的偏好）
    private var systemInputMode: UITextInputMode? { super.textInputMode }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // 使用者按 iPad 鍵盤的地球鍵換鍵盤 → 記住這個選擇（之後不會被改回去），並通知 Mac 換成對應的輸入法
        modeObserver = NotificationCenter.default.addObserver(
            forName: UITextInputMode.currentInputModeDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isFirstResponder, let mode = self.systemInputMode else { return }
            // iOS 切成手寫（它記得的鍵盤）而我們有對應的偏好鍵盤：換回偏好，不當成使用者的選擇
            if KeyboardMatching.isHandwriting(KeyboardMatching.describe(mode).identifier) {
                self.reassertPreferredMode()
                return
            }
            // 剛才是我們因為 Mac 換了輸入法而重新載入鍵盤：這次切換不是使用者選的，不能回送給 Mac（否則會來回循環閃爍）
            guard CACurrentMediaTime() - self.lastProgrammaticSwitchAt > 1.5 else { return }
            // 剛取得焦點時 iOS 會換成它記得的鍵盤，那不是使用者的選擇，不能記住
            guard CACurrentMediaTime() - self.focusGainedAt > 1.0 else { return }
            guard !KeyboardMatching.isHandwriting(KeyboardMatching.describe(mode).identifier) else { return }
            self.preferredMode = mode
            let info = KeyboardMatching.describe(mode)
            self.onKeyboardChanged(info.language, info.identifier)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { modeObserver.map(NotificationCenter.default.removeObserver) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        releaseAncestorPressHandling()
    }

    /// 最近一次取得焦點的時間（用來忽略焦點切換造成的鍵盤變化）
    private var focusGainedAt: CFTimeInterval = 0

    override func becomeFirstResponder() -> Bool {
        releaseAncestorPressHandling()
        focusGainedAt = CACurrentMediaTime()
        let became = super.becomeFirstResponder()
        if became { DispatchQueue.main.async { [weak self] in self?.reassertPreferredMode() } }
        return became
    }

    /// 若 iOS 目前的鍵盤是手寫（重新取得焦點時它會套用記憶），而 Mac 對應的偏好鍵盤不是手寫，就重新載入鍵盤改回偏好
    private func reassertPreferredMode() {
        guard isFirstResponder, let preferredMode, let current = systemInputMode, current != preferredMode,
              KeyboardMatching.isHandwriting(KeyboardMatching.describe(current).identifier),
              !KeyboardMatching.isHandwriting(KeyboardMatching.describe(preferredMode).identifier),
              CACurrentMediaTime() - lastReassertAt > 0.5 else { return }
        // 間隔限制：避免 reloadInputViews 又觸發切換通知造成來回循環
        lastReassertAt = CACurrentMediaTime()
        reloadKeyboardForMacSource()
    }

    private var lastReassertAt: CFTimeInterval = 0

    /// App 自己觸發的鍵盤重新載入都經過這裡，並記下時間，讓切換通知能分辨「使用者選的」與「我們換的」
    private var lastProgrammaticSwitchAt: CFTimeInterval = 0

    private func reloadKeyboardForMacSource() {
        lastProgrammaticSwitchAt = CACurrentMediaTime()
        reloadInputViews()
    }

    /// 實體鍵盤的空白鍵 / Return 在 iPadOS 也會產生 `.select` 按壓事件。
    /// SwiftUI 掛在上層視圖的手勢辨識器若接受按壓，會在輸入法之前把空白鍵吃掉，
    /// 造成注音打不出一聲（ㄈㄚ + 空白鍵 → 沒反應）。上層手勢只需要觸控，不需要按壓。
    private func releaseAncestorPressHandling() {
        var view = superview
        while let current = view {
            current.gestureRecognizers?.forEach { recognizer in
                if !recognizer.allowedPressTypes.isEmpty { recognizer.allowedPressTypes = [] }
            }
            view = current.superview
        }
    }

    // MARK: 直送模式（遠端注音直打）

    var directMode = false
    var onRawKey: ((UInt16, Modifiers) -> Void)?
    var onToggleInputSource: (() -> Void)?

    /// 輸入法正在組字（有底線的注音）時，方向鍵、空白鍵等都交給輸入法
    private var composing: Bool { !(markedTextRange?.isEmpty ?? true) }

    /// `requiresControl`：只攔截含 ⌃ 的組合。空白鍵的純按或 ⇧Space 必須留給輸入法（注音組字）。
    /// ⌃Space / ⌃⇧Space 是 iPadOS 的切換輸入法快捷鍵，不攔截就會跳出手寫鍵盤。
    private static let rawKeys: [(input: String, code: UInt16, requiresControl: Bool)] = [
        (UIKeyCommand.inputUpArrow, MacKey.up, false), (UIKeyCommand.inputDownArrow, MacKey.down, false),
        (UIKeyCommand.inputLeftArrow, MacKey.left, false), (UIKeyCommand.inputRightArrow, MacKey.right, false),
        (UIKeyCommand.inputEscape, MacKey.escape, false), ("\t", MacKey.tab, false),
        (" ", MacKey.space, true),
    ]

    /// 直送模式下要攔截的（按鍵, 修飾鍵）組合；供測試與 `rawKeyCommands` 共用
    static func rawKeyCommandSpecs() -> [(input: String, modifiers: UIKeyModifierFlags)] {
        let modifiers: [UIKeyModifierFlags] = [.shift, .control, .alternate, .command]
        let combos: [UIKeyModifierFlags] = (0..<(1 << modifiers.count)).map { mask in
            modifiers.enumerated().reduce(into: UIKeyModifierFlags()) { result, item in
                if mask & (1 << item.offset) != 0 { result.insert(item.element) }
            }
        }
        return rawKeys.flatMap { key in
            combos.compactMap { flags -> (input: String, modifiers: UIKeyModifierFlags)? in
                if key.requiresControl && !flags.contains(.control) { return nil }
                return (key.input, flags)
            }
        }
    }

    private static let rawKeyCommands: [UIKeyCommand] = rawKeyCommandSpecs().map { spec in
        let command = UIKeyCommand(input: spec.input, modifierFlags: spec.modifiers,
                                   action: #selector(handleRawKeyCommand(_:)))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    override var keyCommands: [UIKeyCommand]? {
        guard directMode, !composing else { return nil }
        return Self.rawKeyCommands
    }

    @objc private func handleRawKeyCommand(_ command: UIKeyCommand) {
        guard let input = command.input,
              let code = Self.rawKeys.first(where: { $0.input == input })?.code else { return }
        onRawKey?(code, KeyMap.modifiers(from: command.modifierFlags))
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard directMode, let key = presses.first?.key, !composing else {
            super.pressesBegan(presses, with: event)
            return
        }
        // 輸入框是空的時候，輸入法不會把 Return 交給 textFieldShouldReturn，這裡直接送到 Mac（有文字時走原本流程）
        if (key.keyCode == .keyboardReturnOrEnter || key.keyCode == .keypadEnter), (text ?? "").isEmpty {
            onRawKey?(MacKey.returnKey, KeyMap.modifiers(from: key.modifierFlags))
            return
        }
        // 中/英鍵（Flip Folio 送出 Caps Lock）→ 切換 Mac 的注音 / 英文
        if key.keyCode.rawValue == 57, key.modifierFlags.subtracting(.alphaShift).isEmpty {
            onToggleInputSource?()
            return
        }
        // Shift + Return（Shift + Enter）：文字欄的 Return 只會送出不帶修飾鍵的 Return，所以這裡直接送到 Mac
        if key.keyCode == .keyboardReturnOrEnter || key.keyCode == .keypadEnter,
           key.modifierFlags.contains(.shift) {
            onRawKey?(MacKey.returnKey, KeyMap.modifiers(from: key.modifierFlags))
            return
        }
        // ⌘ / ⌃ 組合鍵送到 Mac
        if !key.modifierFlags.intersection([.command, .control]).isEmpty,
           let code = KeyMap.macKeyCode(for: key.keyCode) {
            onRawKey?(code, KeyMap.modifiers(from: key.modifierFlags))
            return
        }
        super.pressesBegan(presses, with: event)
    }

    override func deleteBackward() {
        if (text ?? "").isEmpty && markedTextRange == nil {
            onEmptyBackspace?()
        }
        super.deleteBackward()
    }
}
