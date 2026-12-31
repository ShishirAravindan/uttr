import SwiftUI
import UIKit

/// The whole app: setup, a place to try the keyboard, and history. Once set up there is
/// no reason to open it, like Settings on the Mac.
struct HomeView: View {
    @StateObject private var setup = PhoneSetup()
    @State private var draft = ""
    @FocusState private var isTrying: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                setupSection
                BackTapSection(attempts: setup.attempts)
                trySection
                modelSection
                HistorySection(history: setup.history, onClear: setup.clearHistory)
                if let report = setup.report { ReportSection(report: report) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.windowBackground(for: scheme).ignoresSafeArea())
        .foregroundStyle(Color.textPrimary(for: scheme))
        .onChange(of: scenePhase) { _, phase in if phase == .active { setup.refresh() } }
        .onChange(of: isTrying) { setup.refresh() }
        #if DEBUG
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-try") { isTrying = true }
            if arguments.contains("-dictate") {
                for _ in 0..<2 {
                    do { _ = try await DictateIntent().perform() } catch { print("UTTR-CHECK dictate: \(error)") }
                    try? await Task.sleep(for: .seconds(3))
                }
                setup.refresh()
                AttemptLog.attempts.forEach { print("UTTR-CHECK \($0.text)") }
            }
        }
        #endif
    }

    private var header: some View {
        HStack(spacing: 14) {
            PhoneMark(state: headerMark)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("uttr")
                    .font(.title2.weight(.medium))
                    .accessibilityAddTraits(.isHeader)
                Text(setup.isDone ? "Ready. Speech never leaves this iPhone." : "A few steps, once.")
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary(for: scheme))
            }
        }
    }

    private var headerMark: MarkState {
        switch setup.modelStatus {
        case .downloading, .loading: return .loading
        default: return .rest
        }
    }

    // MARK: - Setup

    private var setupSection: some View {
        PhoneSection("Set up") {
            PhoneRow("Microphone", detail: setup.microphone == .denied ? "Turned off in Settings" : nil) {
                if setup.microphone == .granted { Dot(.green, "Allowed") }
                else { LinkButton(setup.microphone == .denied ? "Settings" : "Allow", action: setup.allowMicrophone) }
            }
            PhoneDivider()
            PhoneRow("Speech model", detail: modelDetail) {
                switch setup.modelStatus {
                case .ready: Dot(.green, "Downloaded")
                case .downloading(let percent):
                    Text("\(percent)%")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.textSecondary(for: scheme))
                case .loading: ProgressView()
                case .failed: LinkButton("Try again", action: setup.downloadModel)
                case nil: LinkButton("Download", action: setup.downloadModel)
                }
            }
            PhoneDivider()
            PhoneRow("Keyboard", detail: setup.isKeyboardAdded ? nil : "Keyboards → turn on uttr") {
                if setup.isKeyboardAdded { Dot(.green, "Added") }
                else { LinkButton("Settings", action: setup.openSettings) }
            }
            PhoneDivider()
            PhoneRow("Full Access", detail: fullAccessDetail) {
                if setup.hasFullAccess { Dot(.green, "On") }
                else { LinkButton("Settings", action: setup.openSettings) }
            }
        }
    }

    private var modelDetail: String? {
        if case .failed(let reason) = setup.modelStatus { return reason }
        return setup.choice.name
    }

    private var fullAccessDetail: String? {
        if setup.hasFullAccess { return nil }
        return setup.isKeyboardAdded
            ? "Turn it on, then open the uttr keyboard once below"
            : "iOS needs it for the microphone and the speech model"
    }

    private var trySection: some View {
        PhoneSection("Try it") {
            TextField("Hold the globe key, choose uttr, then tap the mark and speak.", text: $draft, axis: .vertical)
                .lineLimit(3...8)
                .focused($isTrying)
                .padding(16)
        }
    }

    // MARK: - Model

    private var modelSection: some View {
        PhoneSection("Speech model") {
            ForEach(PhoneModel.allCases) { model in
                if model != PhoneModel.allCases.first { PhoneDivider() }
                Button { setup.choose(model) } label: {
                    PhoneRow(model.name, detail: model.note) {
                        if model == setup.choice {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.accentLink(for: scheme))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model == setup.choice ? .isSelected : [])
            }
        }
    }
}

// MARK: - History

private struct HistorySection: View {
    @ObservedObject var history: HistoryManager
    let onClear: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if !history.transcriptions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    PhoneSectionLabel("History")
                    Spacer()
                    LinkButton("Clear", action: onClear).font(.footnote)
                }
                ForEach(history.transcriptions) { HistoryCard(entry: $0) }
            }
        }
    }
}

private struct HistoryCard: View {
    let entry: TranscriptionEntry
    @State private var isCopied = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(Color.textTertiary(for: scheme))
                Text(entry.text)
                    .font(.subheadline)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: copy) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(isCopied ? .green : Color.accentLink(for: scheme))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(-8)
            .accessibilityLabel(isCopied ? "Copied" : "Copy")
        }
        .padding(16)
        .phoneCard()
    }

    private func copy() {
        UIPasteboard.general.string = entry.text
        withAnimation(.easeInOut(duration: 0.2)) { isCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeInOut(duration: 0.2)) { isCopied = false }
        }
    }
}

// MARK: - Measurements

private struct ReportSection: View {
    let report: DictationReport

    var body: some View {
        PhoneSection("Last dictation") {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { PhoneDivider() }
                PhoneRow(row.0) { Text(row.1).font(.subheadline).monospacedDigit() }
            }
        }
    }

    private var rows: [(String, String)] {
        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2f s", $0) } ?? "–" }
        var rows = [
            ("Model", report.model),
            ("Press to first audio", seconds(report.microphoneSeconds)),
            ("Spoken", seconds(report.spokenSeconds)),
            ("Model load", report.loadSeconds.map { seconds($0) } ?? "Already loaded"),
            ("Transcription", seconds(report.transcribeSeconds)),
            ("Keyboard memory", "\(report.memoryMB) MB, \(report.memoryLeftMB) MB left")
        ]
        if let error = report.error { rows.append(("Problem", error)) }
        return rows
    }
}
