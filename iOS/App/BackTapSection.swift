import SwiftUI
import UIKit

/// Setup and results for the Back Tap test.
struct BackTapSection: View {
    let attempts: [Attempt]
    @State private var isCopied = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PhoneSection("Back Tap test") {
            PhoneRow("1. Make a shortcut", detail: "In Shortcuts, tap +, add uttr’s Dictate action, and name it Dictate") {
                LinkButton("Shortcuts") { UIApplication.shared.open(URL(string: "shortcuts://")!) }
            }
            PhoneDivider()
            PhoneRow("2. Turn on Back Tap", detail: "Settings → Accessibility → Touch → Back Tap → Double Tap → Dictate") { EmptyView() }
            PhoneDivider()
            PhoneRow("3. Dictate in another app", detail: "Double-tap the back, speak, double-tap again, then paste") { EmptyView() }
            ForEach(attempts) { attempt in
                PhoneDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(attempt.summary).font(.subheadline.weight(.medium))
                    Text(attempt.date.formatted(date: .omitted, time: .standard) + "\n" + attempt.steps.joined(separator: "\n"))
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary(for: scheme))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            if !attempts.isEmpty {
                PhoneDivider()
                PhoneRow("Results") {
                    LinkButton(isCopied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = attempts.map(\.text).joined(separator: "\n\n")
                        isCopied = true
                    }
                }
            }
        }
    }
}
