import SwiftUI

// The Mac's Settings cards and rows, at sizes for a finger and with Dynamic Type.

struct PhoneSectionLabel: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.caption)
            .tracking(0.44)
            .foregroundStyle(Color.textSecondary(for: scheme))
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PhoneSection<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhoneSectionLabel(label)
            VStack(spacing: 0) { content }
                .phoneCard()
        }
    }
}

struct PhoneRow<Trailing: View>: View {
    let label: String
    let detail: String?
    let trailing: Trailing
    @Environment(\.colorScheme) private var scheme

    init(_ label: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.label = label
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.body)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary(for: scheme))
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
    }
}

struct PhoneDivider: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Rectangle().fill(Color.rowSeparator(for: scheme)).frame(height: 0.5)
    }
}

struct LinkButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentLink(for: scheme))
            .frame(minHeight: 30)
    }
}

struct Dot: View {
    let color: Color
    let description: String

    init(_ color: Color, _ description: String) {
        self.color = color
        self.description = description
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityElement()
            .accessibilityLabel(description)
    }
}

private struct PhoneCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        content
            .background(shape.fill(Color.cardBackground(for: scheme)))
            .overlay(shape.strokeBorder(Color.cardBorder(for: scheme), lineWidth: 0.5))
    }
}

extension View {
    func phoneCard() -> some View { modifier(PhoneCard()) }
}
