import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct UttrWidgets: WidgetBundle {
    var body: some Widget {
        DictationLiveActivity()
        DictateControl()
    }
}

/// Dictate in Control Center and on the Lock Screen.
struct DictateControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.Rakk301.uttr.ios.dictate") {
            ControlWidgetButton(action: DictateIntent()) { Label("Dictate", systemImage: "waveform") }
        }
        .displayName("Dictate")
        .description("Starts recording. Tap again to stop and copy the text.")
    }
}

/// iOS requires this while the microphone is open. An iPhone SE shows it on the Lock Screen.
struct DictationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DictationActivity.self) { context in
            LockScreenView(state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { StillMark(phase: context.state.phase).frame(width: 28, height: 28) }
                DynamicIslandExpandedRegion(.trailing) { StopButton(state: context.state) }
            } compactLeading: {
                StillMark(phase: context.state.phase).frame(width: 18, height: 18)
            } compactTrailing: {
                EmptyView()
            } minimal: {
                StillMark(phase: context.state.phase).frame(width: 18, height: 18)
            }
        }
    }
}

private struct LockScreenView: View {
    let state: DictationActivity.ContentState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 14) {
            StillMark(phase: state.phase).frame(width: 32, height: 32)
            Spacer()
            StopButton(state: state)
        }
        .padding(16)
        .foregroundStyle(Color.textPrimary(for: scheme))
        .activityBackgroundTint(Color.windowBackground(for: scheme))
    }
}

private struct StopButton: View {
    let state: DictationActivity.ContentState

    var body: some View {
        if state.phase == .listening {
            Text(state.startedAt, style: .timer)
                .font(.subheadline)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 60)
            Button("Stop", intent: DictateIntent())
        }
    }
}

/// uttr's mark without motion, which iOS doesn't allow here.
private struct StillMark: View {
    let phase: DictationActivity.Phase

    var body: some View {
        MarkShape(path: path)
            .accessibilityElement()
            .accessibilityLabel(label)
    }

    private var path: CGPath {
        func stroked(_ path: CGPath, _ width: CGFloat) -> CGPath {
            path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
        }
        switch phase {
        case .listening:
            let mark = CGMutablePath()
            mark.addPath(stroked(MarkGeometry.bowl, MarkGeometry.bowlWidth))
            for x in MarkGeometry.eyeX { mark.addPath(stroked(MarkGeometry.eye(x: x), MarkGeometry.eyeWidth)) }
            return mark
        case .transcribing: return stroked(MarkGeometry.clock, 2)
        case .delivered: return MarkGeometry.tickDisc
        case .failed: return stroked(MarkGeometry.triangle, 2)
        }
    }

    private var label: String {
        switch phase {
        case .listening: return "Listening"
        case .transcribing: return "Transcribing"
        case .delivered: return "Copied"
        case .failed: return "Failed"
        }
    }
}

private struct MarkShape: Shape {
    let path: CGPath

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 20
        return Path(path).applying(CGAffineTransform(scaleX: scale, y: scale))
    }
}
