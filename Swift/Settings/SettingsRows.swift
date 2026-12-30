import SwiftUI

struct SettingsPageScaffold<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.windowBackground(for: scheme))
    }
}

struct SectionBlock<Content: View>: View {
    let label: String
    let content: Content

    init(label: String = "", @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    @Environment(\.colorScheme) var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !label.isEmpty {
                Text(label.uppercased())
                    .font(.system(size: 11))
                    .tracking(0.44)
                    .foregroundColor(.textTertiary(for: scheme))
                    .padding(.leading, 4)
            }
            content
        }
    }
}

struct SettingsCard<Content: View>: View {
    let scheme: ColorScheme
    let content: Content

    init(scheme: ColorScheme, @ViewBuilder content: () -> Content) {
        self.scheme = scheme
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.cardBackground(for: scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.cardBorder(for: scheme), lineWidth: 0.5)
                    )
            )
    }
}

struct SettingRow<Content: View>: View {
    let label: String
    var indent: CGFloat = 0
    let scheme: ColorScheme
    let content: Content

    init(label: String, indent: CGFloat = 0, scheme: ColorScheme, @ViewBuilder content: () -> Content) {
        self.label = label
        self.indent = indent
        self.scheme = scheme
        self.content = content()
    }

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.textPrimary(for: scheme))
                .padding(.leading, indent)
            Spacer()
            content
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }
}

struct RowDivider: View {
    let scheme: ColorScheme
    var body: some View {
        Rectangle()
            .fill(Color.rowSeparator(for: scheme))
            .frame(height: 0.5)
    }
}

struct SettingsActionButton: View {
    let icon: String
    let label: String
    let scheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(.accentLink(for: scheme))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isHovered ? Color.accentLink(for: scheme).opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { isHovered = $0 }
    }
}

struct PickerLabel: View {
    let text: String
    let scheme: ColorScheme
    var minWidth: CGFloat = 220

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(.textPrimary(for: scheme))
                .lineLimit(1)
            Spacer(minLength: 8)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10))
                .foregroundColor(
                    scheme == .dark
                    ? Color(hex: 0xF5F1EA, opacity: 0.55)
                    : Color(hex: 0x1F1D1A, opacity: 0.60)
                )
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .frame(minWidth: minWidth)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.pickerBackground(for: scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.pickerBorder(for: scheme), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.04), radius: 2, x: 0, y: 1)
        )
    }
}

struct StatusDot: View {
    enum State { case ok, busy, bad, idle }

    let state: State
    let description: String

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .help(description)
            .accessibilityElement()
            .accessibilityLabel(description)
    }

    private var color: Color {
        switch state {
        case .ok: return Color(nsColor: .systemGreen)
        case .busy: return Color(nsColor: .systemOrange)
        case .bad: return Color(nsColor: .systemRed)
        case .idle: return Color(nsColor: .systemGray)
        }
    }
}
