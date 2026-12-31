import SwiftUI
import UIKit

/// What the keyboard's keys do to the text field.
struct KeyboardKeys {
    var insert: (String) -> Void = { _ in }
    var deleteBackward: () -> Void = {}
    var moveCursor: (Int) -> Void = { _ in }
    var configureGlobe: (UIButton) -> Void = { _ in }
}

@MainActor
final class KeyboardModel: ObservableObject {
    @Published var lastResult: TranscriptionEntry?
    @Published var returnKey: UIReturnKeyType = .default
    /// Relative times are measured from the moment the keyboard appears.
    @Published var openedAt = Date()
    @Published var isShort = false
    /// iPhones with a home button leave the globe key to the keyboard. Others draw their own.
    @Published var showsGlobe = false
}

/// The keyboard: Quick Controls' tiles, the mark as the one control, and only the keys
/// that repair or send what was said. The globe key leads back to typing.
struct KeyboardView: View {
    let phase: DictationSession.Phase
    @ObservedObject var model: KeyboardModel
    let keys: KeyboardKeys
    let onPress: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 8) {
            if !model.isShort { lastResultTile }
            markPad
            HStack(spacing: 6) {
                if model.showsGlobe {
                    GlobeKey(configure: keys.configureGlobe)
                        .frame(width: 44)
                        .tile()
                }
                SpaceKey(insert: { keys.insert(" ") }, moveCursor: keys.moveCursor)
                DeleteKey(action: keys.deleteBackward)
                    .frame(width: 56)
                returnKey
                    .frame(width: 84)
            }
            .frame(height: 44)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .foregroundStyle(Color.textPrimary(for: scheme))
    }

    // MARK: - Last result

    private var lastResultTile: some View {
        let last = model.lastResult
        return Button { last.map { keys.insert($0.text) } } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(last.map { "Last result · " + QuickControls.age(of: $0.timestamp, now: model.openedAt) } ?? "Last result")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textSecondary(for: scheme))
                    Text(last?.text ?? "Nothing yet")
                        .font(.system(size: 13))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if last != nil {
                    Image(systemName: "text.insert")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.textSecondary(for: scheme))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .tile()
        }
        .buttonStyle(KeyStyle())
        .disabled(last == nil)
        .accessibilityLabel("Insert last result")
        .accessibilityValue(last?.text ?? "Nothing yet")
    }

    // MARK: - The mark

    private var markPad: some View {
        Button(action: onPress) {
            VStack(spacing: 6) {
                PhoneMark(state: phase.mark)
                    .frame(width: model.isShort || phase.message != nil ? 48 : 76,
                           height: model.isShort || phase.message != nil ? 48 : 76)
                if let message = phase.message {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.textSecondary(for: scheme))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tile()
        }
        .buttonStyle(KeyStyle())
        .accessibilityLabel(phase == .listening ? "Stop dictating" : "Dictate")
        .accessibilityValue(phase.message ?? phase.mark.accessibilityValue)
        .accessibilityAddTraits(.startsMediaSession)
    }

    // MARK: - Return

    private var returnKey: some View {
        Button { keys.insert("\n") } label: {
            Group {
                if let title = model.returnKey.title {
                    Text(title).font(.system(size: 15, weight: .medium))
                } else {
                    Image(systemName: "return").font(.system(size: 16, weight: .medium))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tile()
        }
        .buttonStyle(KeyStyle())
        .accessibilityLabel(model.returnKey.title ?? "Return")
    }
}

extension DictationSession.Phase {
    var mark: MarkState {
        switch self {
        case .loading: return .loading
        case .rest: return .rest
        case .listening: return .listening
        case .transcribing: return .transcribing
        case .delivered: return .delivered
        case .failed, .blocked: return .failed
        }
    }

    /// Words appear only when something needs the person. Otherwise the mark says it.
    var message: String? {
        switch self {
        case .failed(let message), .blocked(let message): return message
        default: return nil
        }
    }
}

private extension UIReturnKeyType {
    var title: String? {
        switch self {
        case .send: return "Send"
        case .search, .google, .yahoo: return "Search"
        case .go: return "Go"
        case .done: return "Done"
        case .next: return "Next"
        case .join: return "Join"
        case .route: return "Route"
        case .continue: return "Continue"
        default: return nil
        }
    }
}

// MARK: - Keys

private struct Tile: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        content
            .background(shape.fill(Color.textPrimary(for: scheme).opacity(0.06)))
            .contentShape(shape)
    }
}

private extension View {
    func tile() -> some View { modifier(Tile()) }
}

/// A press is one dip in opacity, like the menu-bar mark's nudge.
private struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// Space. Slide along it to move the cursor.
private struct SpaceKey: View {
    let insert: () -> Void
    let moveCursor: (Int) -> Void
    @State private var steps = 0
    @GestureState private var isDown = false
    @State private var isSliding = false
    @Environment(\.colorScheme) private var scheme

    private static let pointsPerCharacter: CGFloat = 9

    var body: some View {
        Text("space")
            .font(.system(size: 15))
            .foregroundStyle(Color.textSecondary(for: scheme))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tile()
            .opacity(isDown ? 0.5 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, down, _ in down = true }
                    .onChanged { drag in
                        let target = Int(drag.translation.width / Self.pointsPerCharacter)
                        guard target != steps else { return }
                        isSliding = true
                        moveCursor(target - steps)
                        steps = target
                    }
                    .onEnded { _ in if !isSliding { insert() } }
            )
            // Also runs when iOS cancels the touch, which `onEnded` does not.
            .onChange(of: isDown) { _, down in
                if !down { steps = 0; isSliding = false }
            }
            .accessibilityElement()
            .accessibilityLabel("Space")
            .accessibilityAddTraits(.isKeyboardKey)
            .accessibilityAction { insert() }
    }
}

/// Deletes once, then repeats while held.
private struct DeleteKey: View {
    let action: () -> Void
    @State private var repeating: Task<Void, Never>?
    @State private var isDown = false

    var body: some View {
        Image(systemName: "delete.left")
            .font(.system(size: 17, weight: .medium))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tile()
            .opacity(isDown ? 0.5 : 1)
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 60, perform: {}) { pressing in
                isDown = pressing
                repeating?.cancel()
                guard pressing else { return }
                action()
                repeating = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    while !Task.isCancelled {
                        action()
                        try? await Task.sleep(for: .milliseconds(80))
                    }
                }
            }
            .onDisappear { repeating?.cancel() }
            .accessibilityElement()
            .accessibilityLabel("Delete")
            .accessibilityAddTraits(.isKeyboardKey)
            .accessibilityAction { action() }
    }
}

/// A UIKit button, because iOS shows its keyboard list from the button's own touch events.
private struct GlobeKey: UIViewRepresentable {
    let configure: (UIButton) -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "globe", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)),
                        for: .normal)
        button.accessibilityLabel = "Next keyboard"
        configure(button)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.tintColor = UIColor(Color.textPrimary(for: context.environment.colorScheme))
    }
}
