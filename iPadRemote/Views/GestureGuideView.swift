import SwiftUI

/// 手勢教學：第一次連線時自動顯示，之後可從工具列「更多」再次打開
struct GestureGuideView: View {
    @Binding var trackpadMode: Bool
    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let icon: String
        let gesture: String
        let result: String
        var id: String { gesture }
    }

    private var items: [Item] {
        let basics = trackpadMode
            ? [Item(icon: "hand.draw", gesture: "單指滑動", result: "移動游標"),
               Item(icon: "hand.tap", gesture: "點一下", result: "在游標位置按左鍵"),
               Item(icon: "arrow.up.and.down", gesture: "兩指滑動", result: "捲動")]
            : [Item(icon: "hand.tap", gesture: "點一下", result: "在手指位置按左鍵"),
               Item(icon: "arrow.up.and.down", gesture: "單指滑動", result: "捲動"),
               Item(icon: "arrow.up.and.down.and.arrow.left.and.right", gesture: "放大或打字時兩指滑動", result: "移動畫面")]
        return basics + [
            Item(icon: "contextualmenu.and.cursorarrow", gesture: "兩指點一下", result: "按右鍵"),
            Item(icon: "hand.point.up.left.and.text", gesture: "長按後拖移", result: "拖曳、選取文字"),
            Item(icon: "arrow.up.left.and.arrow.down.right", gesture: "兩指張開或捏合", result: "放大或縮小畫面"),
            Item(icon: "rectangle.3.group", gesture: "三指上滑", result: "Mission Control"),
            Item(icon: "rectangle.split.3x1", gesture: "三指左右滑", result: "切換桌面"),
        ]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("操作方式", selection: $trackpadMode) {
                        Text("直接觸控").tag(false)
                        Text("觸控板").tag(true)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(trackpadMode ? "像 MacBook 觸控板，適合需要精準點選的時候。" : "像操作 iPad 一樣，直接點畫面上的東西。")
                }
                Section {
                    ForEach(items) { item in
                        LabeledContent {
                            Text(item.result)
                        } label: {
                            Label(item.gesture, systemImage: item.icon)
                        }
                    }
                }
            }
            .navigationTitle("操作手勢")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("開始使用") { dismiss() }
                        .accessibilityIdentifier("gestureGuideDone")
                }
            }
        }
    }
}
