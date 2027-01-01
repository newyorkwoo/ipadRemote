import SwiftUI

extension View {
    /// iPadOS 26+ 使用 Liquid Glass；較舊系統使用毛玻璃材質
    @ViewBuilder
    func glass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.15), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        }
    }
}

/// 工具列項目的外觀：圖示，空間足夠時下方加上文字
struct ToolbarItemLabel: View {
    let title: String
    let systemImage: String
    var showsTitle = true

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .frame(height: 22)
            if showsTitle {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
        }
        .frame(minWidth: showsTitle ? 48 : 40, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

/// 工具列按鈕
struct GlassIconButton: View {
    let title: String
    let systemImage: String
    var showsTitle = true
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ToolbarItemLabel(title: title, systemImage: systemImage, showsTitle: showsTitle)
                .foregroundStyle(isActive ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
    }
}

/// 底部提示泡泡
struct Toast: View {
    let text: String
    var systemImage = "checkmark.circle.fill"

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .glass(in: Capsule())
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
