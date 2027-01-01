import SwiftUI

struct RemoteSessionView: View {
    @ObservedObject var client: RemoteClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var lock: AppLock

    @AppStorage("trackpadMode") private var trackpadMode = false
    @AppStorage("liveTyping") private var liveTyping = true
    @AppStorage("usePaste") private var usePaste = false
    @State private var stickyModifiers: Modifiers = []
    @State private var showKeyboard = false
    @State private var textFocused = false
    @State private var directFocused = false
    @State private var toolbarExpanded = true
    @State private var zoomScale: CGFloat = 1
    @State private var keyboardTop: CGFloat?
    @State private var showGuide = false
    @AppStorage("gestureGuideShown") private var gestureGuideShown = false
    /// 是否接著實體鍵盤。沒有實體鍵盤時，直打用的隱藏輸入框會把 iPad 螢幕鍵盤叫出來，所以不啟用

    /// 注音直打（用 iPad 注音組字）已停用：它需要螢幕鍵盤才能選字與刪除，會讓鍵盤自己跑出來。
    /// 停用後，實體鍵盤的按鍵直接送到 Mac，由 Mac 端的輸入法打字；螢幕鍵盤只在按鍵盤圖示時出現。
    private static let directTypingEnabled = false

    /// Mac 目前選中的是注音（且使用者開啟直打）：遠端按鍵直接走 iPad 注音組字
    private var directActive: Bool {
        Self.directTypingEnabled && liveTyping && client.state == .connected
            && (client.inputSources.first(where: \.isSelected)?.id.contains("Zhuyin") ?? false)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            RemoteScreen(client: client, trackpadMode: trackpadMode, stickyModifiers: $stickyModifiers,
                         textInputActive: (showKeyboard && textFocused) || directActive || showGuide,
                         zoomScale: $zoomScale,
                         keyboardTop: showKeyboard && client.state == .connected ? keyboardTop : nil)
                .focusEffectDisabled()   // 遠端畫面拿到鍵盤焦點時不顯示藍框
                .ignoresSafeArea()
                .opacity(client.state == .connected ? 1 : 0.35)
                .blur(radius: client.state == .connected ? 0 : 8)
                .animation(.easeInOut(duration: 0.3), value: client.state == .connected)

            // 注音直打：Mac 目前是注音、且遠端畫面可輸入時，按鍵交給 iPad 的注音輸入法組字，選定的中文送到 Mac 的 VS Code 等 App
            if directActive {
                LiveTextField(placeholder: "", liveMode: true,
                              isFocused: $directFocused,
                              macInputSourceID: client.inputSources.first(where: \.isSelected)?.id,
                              onInsert: { text in client.send(.text(text, usePaste: false)) },
                              onDelete: { count in
                                  for _ in 0..<count { client.send(.keyPress(keyCode: MacKey.delete, modifiers: [])) }
                              },
                              onReturn: { _, modifiers in client.send(.keyPress(keyCode: MacKey.returnKey, modifiers: modifiers)) },
                              directMode: true,
                              onRawKey: { code, modifiers in client.send(.keyPress(keyCode: code, modifiers: modifiers)) },
                              onToggleInputSource: { client.send(.toggleChineseEnglish) })
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .onAppear { directFocused = true }
            }

            if client.state != .connected {
                ConnectionStatusCard(client: client, onClose: close)
                    .transition(.scale(scale: 0.95).combined(with: .opacity))
            }

            VStack(spacing: 10) {
                toolbar
                if let notice = client.notice {
                    noticeBanner(notice)
                }
                if zoomScale > 1 { zoomResetButton }
                Spacer()
                if showKeyboard && client.state == .connected {
                    KeyboardPanel(client: client,
                                  liveTyping: $liveTyping,
                                  usePaste: $usePaste,
                                  stickyModifiers: $stickyModifiers,
                                  // 注音直打時面板的輸入框不取得焦點，文字直接走遠端畫面
                                  textFocused: Binding(get: { textFocused && !directActive },
                                                       set: { textFocused = $0 }),
                                  onHide: { withAnimation(.spring) { showKeyboard = false; textFocused = false } })
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { keyboardTop = $0 }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .animation(.spring(duration: 0.35), value: client.state)
        .animation(.spring(duration: 0.35), value: client.notice)
        .onAppear {
            client.inputBlocked = lock.isLocked
            client.connect()
        }
        // App 上鎖時不送出任何滑鼠、鍵盤、文字（硬體鍵盤的按鍵仍會送到遠端畫面元件，這裡一律擋下）
        .onChange(of: lock.isLocked) { _, locked in client.inputBlocked = locked }
        .onDisappear { client.disconnect() }
        // 第一次連上時教一次手勢
        .onChange(of: client.state) { _, state in
            if state == .connected && !gestureGuideShown {
                gestureGuideShown = true
                showGuide = true
            }
        }
        .sheet(isPresented: $showGuide) { GestureGuideView(trackpadMode: $trackpadMode) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { client.appDidBecomeActive() }
        }
        .onChange(of: client.notice) { _, notice in
            guard let notice else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                if client.notice == notice { client.notice = nil }
            }
        }
    }

    private func close() {
        client.disconnect()
        dismiss()
    }

    // MARK: 工具列

    @ViewBuilder
    private var toolbar: some View {
        if toolbarExpanded {
            // 空間不夠（直向、分割畫面）時只顯示圖示
            ViewThatFits(in: .horizontal) {
                expandedToolbar(titles: true)
                expandedToolbar(titles: false)
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        } else {
            Button {
                withAnimation(.spring) { toolbarExpanded = true }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展開工具列")
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func expandedToolbar(titles: Bool) -> some View {
        HStack(spacing: 2) {
            GlassIconButton(title: "結束", systemImage: "xmark", showsTitle: titles, action: close)
                .accessibilityIdentifier("closeButton")
            statusPill
            Divider().frame(height: 22).padding(.horizontal, 4)

            GlassIconButton(title: trackpadMode ? "觸控板" : "觸控",
                            systemImage: trackpadMode ? "rectangle.and.hand.point.up.left" : "hand.point.up.left",
                            showsTitle: titles, isActive: trackpadMode) {
                trackpadMode.toggle()
                client.notice = trackpadMode ? "觸控板模式：手指相對移動游標" : "直接觸控：游標跟著手指"
            }
            GlassIconButton(title: "鍵盤", systemImage: "keyboard", showsTitle: titles, isActive: showKeyboard) {
                withAnimation(.spring) {
                    showKeyboard.toggle()
                    textFocused = showKeyboard
                }
            }
            .accessibilityIdentifier("keyboardButton")
            inputSourceMenu(titles: titles)
            shortcutsMenu(titles: titles)
            displayMenu(titles: titles)
            GlassIconButton(title: "聲音", systemImage: client.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                            showsTitle: titles, isActive: client.audioEnabled) {
                client.audioEnabled.toggle()
                client.notice = client.audioEnabled ? "已開啟 Mac 聲音" : "已關閉 Mac 聲音"
            }
            .accessibilityIdentifier("audioButton")
            .accessibilityValue(client.audioEnabled ? "on" : "off")
            moreMenu(titles: titles)

            Divider().frame(height: 22).padding(.horizontal, 4)
            GlassIconButton(title: "收合", systemImage: "chevron.up", showsTitle: titles) {
                withAnimation(.spring) { toolbarExpanded = false }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .glass(in: Capsule())
    }

    private var statusColor: Color {
        switch client.state {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .failed: return .red
        case .idle: return .gray
        }
    }

    private var statusPill: some View {
        HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
            Text(client.hostInfo?.computerName ?? client.device.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let ms = client.latencyMs, client.state == .connected {
                // 網路延遲：iPad 送出的操作到 Mac 再回來所花的時間（毫秒），不是倒數計時
                Label("\(ms) ms", systemImage: "wifi")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(ms < 60 ? Color.secondary : (ms < 150 ? Color.orange : Color.red))
                    .help("網路延遲（來回毫秒數）")
            }
            if let route = client.routeDescription {
                // 連線路徑：區網、Tailscale 直連，或 Tailscale 中繼（中繼延遲通常較高）
                Text(route)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("connectionRoute")
            }
            Image(systemName: "lock.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connectionStatus")
        .accessibilityValue(client.state == .connected ? "connected" : "notConnected")
    }

    private var zoomResetButton: some View {
        Button {
            zoomScale = 1
        } label: {
            Label("\(Int((zoomScale * 100).rounded()))%・還原", systemImage: "arrow.down.right.and.arrow.up.left")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("zoomResetButton")
    }

    private func moreMenu(titles: Bool) -> some View {
        Menu {
            Button("貼上 iPad 的文字", systemImage: "doc.on.clipboard") {
                if let text = UIPasteboard.general.string, !text.isEmpty {
                    client.send(.text(text, usePaste: true))
                } else {
                    client.notice = "iPad 剪貼簿裡沒有文字"
                }
            }
            Toggle(isOn: $client.clipboardSyncEnabled) {
                Label("剪貼簿同步", systemImage: "arrow.left.arrow.right")
            }
            Button("點亮 Mac 螢幕", systemImage: "sun.max") { client.send(.wakeDisplay) }
            Button("操作手勢", systemImage: "questionmark.circle") { showGuide = true }
        } label: {
            ToolbarItemLabel(title: "更多", systemImage: "ellipsis.circle", showsTitle: titles)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityIdentifier("moreMenu")
    }

    private func inputSourceMenu(titles: Bool) -> some View {
        Menu {
            Section("Mac 輸入法") {
                ForEach(client.inputSources) { source in
                    Button {
                        client.send(.selectInputSource(id: source.id))
                    } label: {
                        if source.isSelected {
                            Label(source.displayName, systemImage: "checkmark")
                        } else {
                            Text(source.displayName)
                        }
                    }
                }
            }
            Button("切換到下一個輸入法", systemImage: "arrow.triangle.2.circlepath") {
                client.send(.nextInputSource)
            }
        } label: {
            // 直接顯示目前的輸入法名稱，不用打開選單就知道
            ToolbarItemLabel(title: client.inputSources.first(where: \.isSelected)?.displayName ?? "輸入法",
                             systemImage: "globe", showsTitle: true)
                .frame(maxWidth: 80)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityIdentifier("inputSourceMenu")
    }

    private func shortcutsMenu(titles: Bool) -> some View {
        Menu {
            Section("系統") {
                shortcut("Spotlight", "magnifyingglass", MacKey.space, .command)
                shortcut("Mission Control", "rectangle.3.group", MacKey.up, .control)
                shortcut("切換 App", "square.on.square", MacKey.tab, .command)
                shortcut("強制結束…", "xmark.octagon", MacKey.escape, [.command, .option])
                shortcut("截圖（選取範圍）", "camera.viewfinder", 0x15 /* 4 */, [.command, .shift])
                shortcut("鎖定螢幕", "lock", MacKey.q, [.command, .control])
            }
            Section("編輯") {
                shortcut("拷貝", "doc.on.doc", MacKey.c, .command)
                shortcut("貼上", "doc.on.clipboard", MacKey.v, .command)
                shortcut("全選", "selection.pin.in.out", MacKey.a, .command)
                shortcut("還原", "arrow.uturn.backward", MacKey.z, .command)
                shortcut("關閉視窗", "xmark.square", MacKey.w, .command)
                shortcut("結束 App", "power", MacKey.q, .command)
            }
            Section("功能鍵") {
                ForEach(Array(zip(1...12, [MacKey.f1, MacKey.f2, MacKey.f3, MacKey.f4, MacKey.f5, MacKey.f6,
                                           MacKey.f7, MacKey.f8, MacKey.f9, MacKey.f10, MacKey.f11, MacKey.f12])),
                        id: \.0) { index, code in
                    Button("F\(index)") { client.send(.keyPress(keyCode: code, modifiers: [])) }
                }
            }
        } label: {
            ToolbarItemLabel(title: "快捷鍵", systemImage: "command", showsTitle: titles)
        }
        .buttonStyle(.plain)
    }

    private func shortcut(_ title: String, _ icon: String, _ key: UInt16, _ modifiers: Modifiers) -> some View {
        Button(title, systemImage: icon) {
            client.send(.keyPress(keyCode: key, modifiers: modifiers))
        }
    }

    private func displayMenu(titles: Bool) -> some View {
        Menu {
            if let displays = client.hostInfo?.displays, displays.count > 1 {
                Section("螢幕") {
                    ForEach(displays) { display in
                        Button {
                            client.send(.selectDisplay(id: display.id))
                        } label: {
                            if display.id == client.currentDisplayID {
                                Label(display.name, systemImage: "checkmark")
                            } else {
                                Text(display.name)
                            }
                        }
                    }
                }
            }
            Picker("畫質", selection: $client.quality) {
                ForEach(StreamQuality.allCases) { quality in
                    Text(quality.title).tag(quality)
                }
            }
            Picker(selection: $client.interfaceScale) {
                ForEach(InterfaceScale.allCases) { scale in
                    Text(scale.title).tag(scale)
                }
            } label: {
                Label("Mac 介面大小", systemImage: "textformat.size")
                Text("連線期間暫時調低 Mac 螢幕解析度，斷線後還原")
            }
            .pickerStyle(.menu)
            Section {
                Button("喚醒 Mac（Wake‑on‑LAN）", systemImage: "power") { client.wakeMac() }
            }
        } label: {
            ToolbarItemLabel(title: "螢幕", systemImage: "display", showsTitle: titles)
        }
        .buttonStyle(.plain)
    }

    private func noticeBanner(_ text: String) -> some View {
        Label(text, systemImage: "info.circle.fill")
            .accessibilityIdentifier("noticeBanner")
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glass(in: Capsule())
            .onTapGesture { client.notice = nil }
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - 連線狀態卡

private struct ConnectionStatusCard: View {
    @ObservedObject var client: RemoteClient
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            icon
                .font(.system(size: 44, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .frame(height: 56)

            VStack(spacing: 6) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if case .failed = client.state {
            } else {
                ProgressView().controlSize(.large)
            }

            HStack(spacing: 12) {
                Button("結束", role: .cancel, action: onClose)
                    .buttonStyle(.bordered)
                if !client.device.macAddress.isEmpty {
                    Button {
                        client.wakeMac()
                    } label: {
                        Label("喚醒 Mac", systemImage: "power")
                    }
                    .buttonStyle(.bordered)
                }
                if case .failed = client.state {
                    Button("重試") { client.retryNow() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)

            if let sent = client.lastWakeSent {
                Text("已於 \(sent.formatted(date: .omitted, time: .standard)) 送出喚醒封包")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: 420)
        .accessibilityIdentifier("connectionCard")
        .glass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    @ViewBuilder
    private var icon: some View {
        switch client.state {
        case .failed:
            Image(systemName: "exclamationmark.lock.fill").foregroundStyle(.red)
        case .reconnecting:
            Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
        default:
            Image(systemName: client.device.isLaptop ? "laptopcomputer" : "desktopcomputer")
                .foregroundStyle(.blue)
        }
    }

    private var title: String {
        switch client.state {
        case .idle, .connecting: return "正在連線到「\(client.device.name)」"
        case .connected: return ""
        case .reconnecting(let attempt, _): return attempt > 3 ? "正在嘗試喚醒並重新連線…" : "正在重新連線…"
        case .failed: return "無法連線"
        }
    }

    private var subtitle: String {
        switch client.state {
        case .idle, .connecting: return "建立加密連線中"
        case .connected: return ""
        case .reconnecting(let attempt, let reason): return "\(reason)\n第 \(attempt) 次嘗試・網路恢復後會自動連上"
        case .failed(let message): return message
        }
    }
}

// MARK: - 鍵盤面板

private struct KeyboardPanel: View {
    @ObservedObject var client: RemoteClient
    @Binding var liveTyping: Bool
    @Binding var usePaste: Bool
    @Binding var stickyModifiers: Modifiers
    @Binding var textFocused: Bool
    let onHide: () -> Void
    @State private var fieldResetToken = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Picker("模式", selection: $liveTyping) {
                    Text("即時").tag(true)
                    Text("整段").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 120)

                LiveTextField(placeholder: liveTyping ? "直接輸入，會即時傳到 Mac…" : "輸入整段文字後按傳送…",
                              liveMode: liveTyping,
                              resetToken: fieldResetToken,
                              isFocused: $textFocused,
                              macInputSourceID: client.inputSources.first(where: \.isSelected)?.id,
                              onKeyboardChanged: { language, identifier in
                                  let sources = client.inputSources
                                  guard let i = KeyboardMatching.macSourceIndex(forIPadLanguage: language,
                                                                                identifier: identifier,
                                                                                sources: sources),
                                        !sources[i].isSelected else { return }
                                  client.send(.selectInputSource(id: sources[i].id))
                              },
                              onInsert: { text in sendText(text) },
                              onDelete: { count in
                                  for _ in 0..<count { client.send(.keyPress(keyCode: MacKey.delete, modifiers: [])) }
                              },
                              onReturn: { text, modifiers in
                                  if text.isEmpty {
                                      client.send(.keyPress(keyCode: MacKey.returnKey, modifiers: modifiers))
                                  } else {
                                      sendText(text)
                                  }
                              })
                    .frame(height: 22)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.tertiarySystemFill), in: Capsule())

                Toggle(isOn: $usePaste) {
                    Image(systemName: "doc.on.clipboard")
                }
                .toggleStyle(.button)
                .help("用剪貼簿貼上（Mac 輸入法攔截文字時使用）")

                Button(action: onHide) {
                    Image(systemName: "keyboard.chevron.compact.down")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                key("esc", MacKey.escape)
                key("⇥", MacKey.tab)
                modifier("⌘", .command)
                modifier("⌥", .option)
                modifier("⌃", .control)
                modifier("⇧", .shift)
                Spacer(minLength: 8)
                key("←", MacKey.left)
                key("↑", MacKey.up)
                key("↓", MacKey.down)
                key("→", MacKey.right)
                Spacer(minLength: 8)
                key("⌫", MacKey.delete)
                key("↩", MacKey.returnKey)
            }
        }
        .padding(14)
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .frame(maxWidth: 900)
    }

    private func sendText(_ text: String) {
        if !stickyModifiers.isEmpty, text.count == 1, let scalar = text.lowercased().unicodeScalars.first,
           let code = Self.letterKeyCodes[Character(scalar)] {
            // 例如按住 ⌘ 再打 c → ⌘C
            client.send(.keyPress(keyCode: code, modifiers: stickyModifiers))
            stickyModifiers = []
            fieldResetToken += 1
            return
        }
        client.send(.text(text, usePaste: usePaste || text.count > 300))
    }

    private func key(_ label: String, _ code: UInt16) -> some View {
        Button {
            client.send(.keyPress(keyCode: code, modifiers: stickyModifiers))
            stickyModifiers = []
            fieldResetToken += 1
        } label: {
            Text(label)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .frame(minWidth: 34, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 10))
    }

    private func modifier(_ label: String, _ value: Modifiers) -> some View {
        let active = stickyModifiers.contains(value)
        return Button {
            if active { stickyModifiers.remove(value) } else { stickyModifiers.insert(value) }
        } label: {
            Text(label)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .frame(minWidth: 34, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 10))
        .tint(active ? .accentColor : nil)
        .background(active ? Color.accentColor.opacity(0.25) : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private static let letterKeyCodes: [Character: UInt16] = {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        let codes: [UInt16] = [0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E,
                               0x2D, 0x1F, 0x23, 0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06]
        return Dictionary(uniqueKeysWithValues: zip(letters, codes))
    }()
}
