import SwiftUI

struct AcknowledgementsView: View {
    private struct Project: Identifiable {
        let name: String
        let maker: String
        let license: String
        let url: URL
        var id: String { name }
    }

    /// The packages uttr depends on directly. Update when adding or removing one.
    private static let projects = [
        Project(name: "FluidAudio", maker: "FluidInference", license: "Apache 2.0",
                url: URL(string: "https://github.com/FluidInference/FluidAudio")!),
        Project(name: "MLX Swift", maker: "Apple", license: "MIT",
                url: URL(string: "https://github.com/ml-explore/mlx-swift")!),
        Project(name: "MLX Audio Swift", maker: "Prince Canuma", license: "MIT",
                url: URL(string: "https://github.com/Blaizzy/mlx-audio-swift")!),
        Project(name: "Sparkle", maker: "Sparkle Project", license: "MIT",
                url: URL(string: "https://github.com/sparkle-project/Sparkle")!),
        Project(name: "Swift Hugging Face", maker: "Hugging Face", license: "Apache 2.0",
                url: URL(string: "https://github.com/huggingface/swift-huggingface")!),
        Project(name: "Yams", maker: "JP Simard", license: "MIT",
                url: URL(string: "https://github.com/jpsim/Yams")!),
    ]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Acknowledgements")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.textPrimary(for: scheme))
                    Text("uttr is built on these open-source projects.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.textSecondary(for: scheme))
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            Rectangle().fill(Color.rowSeparator(for: scheme)).frame(height: 0.5)
            VStack(spacing: 0) {
                ForEach(Array(Self.projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 {
                        Rectangle().fill(Color.rowSeparator(for: scheme)).frame(height: 0.5)
                    }
                    row(project)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.cardBackground(for: scheme)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cardBorder(for: scheme), lineWidth: 0.5))
            .padding(16)
        }
        .frame(width: 420)
        .background(Color.windowBackground(for: scheme))
        // Done already has Return, and a button takes only one shortcut.
        .background {
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func row(_ project: Project) -> some View {
        Link(destination: project.url) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.textPrimary(for: scheme))
                    Text(project.maker)
                        .font(.system(size: 11.5))
                        .foregroundColor(.textSecondary(for: scheme))
                }
                Spacer(minLength: 8)
                Text(project.license)
                    .font(.system(size: 10.5))
                    .foregroundColor(.textSecondary(for: scheme))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.rowSeparator(for: scheme)))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9))
                    .foregroundColor(.accentLink(for: scheme))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(project.url.absoluteString)
        .accessibilityLabel("\(project.name) by \(project.maker), \(project.license). Opens on GitHub.")
    }
}
