import Foundation
import SwiftUI
import Yams
import Carbon

// MARK: - New settings structs

struct FluidAudioSettings: Codable {
    var modelVersion: String = "v3"

    enum CodingKeys: String, CodingKey {
        case modelVersion = "model_version"
    }
}

struct AudioSettings: Codable {
    /// Core Audio device UID. `nil` follows the system default input.
    var inputDeviceUID: String?

    enum CodingKeys: String, CodingKey {
        case inputDeviceUID = "input_device_uid"
    }
}

struct HistorySettings: Codable {
    var maxEntries: Int = HistoryManager.defaultMaxEntries

    enum CodingKeys: String, CodingKey {
        case maxEntries = "max_entries"
    }

    init(maxEntries: Int = HistoryManager.defaultMaxEntries) {
        self.maxEntries = maxEntries
    }

    /// A missing key keeps its default, so a partial block doesn't reset every setting.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        maxEntries = try container.decodeIfPresent(Int.self, forKey: .maxEntries) ?? maxEntries
    }
}

struct CleanupSettings: Codable {
    /// `nil` uses the built-in prompt, so improvements to it reach anyone who hasn't edited it.
    var prompt: String?
    /// Clean each dictation before pasting it. Off by default.
    var cleanDictation = false
    var baseURL: String?
    var model: String?

    enum CodingKeys: String, CodingKey {
        case prompt, model
        case baseURL = "base_url"
        case cleanDictation = "clean_dictation"
    }

    init(prompt: String? = nil, cleanDictation: Bool = false, baseURL: String? = nil, model: String? = nil) {
        self.prompt = prompt
        self.cleanDictation = cleanDictation
        self.baseURL = baseURL
        self.model = model
    }

    /// Missing keys keep their defaults, so a partial block doesn't reset every setting.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = (try? container.decodeIfPresent(String.self, forKey: .baseURL)) ?? nil
        model = (try? container.decodeIfPresent(String.self, forKey: .model)) ?? nil
        prompt = try container.decodeIfPresent(String.self, forKey: .prompt)
        cleanDictation = try container.decodeIfPresent(Bool.self, forKey: .cleanDictation) ?? false
    }
}

// MARK: - Serialization schema (written to disk)

private struct SerializedAppConfig: Codable {
    var provider: String
    var fluidAudio: FluidAudioSettings
    var hotkey: HotkeyConfig
    /// Optional so configs written before input-device selection still decode —
    /// a decode failure here would reset every other setting.
    var audio: AudioSettings?
    // Optional for the same reason as `audio`.
    var history: HistorySettings?
    var readAloudVoice: String?
    var readAloudHotkey: HotkeyConfig?
    var cleanupHotkey: HotkeyConfig?
    var cleanup: CleanupSettings?
    var readAloud: ReadAloudSettings?

    enum CodingKeys: String, CodingKey {
        case provider
        case fluidAudio = "fluid_audio"
        case hotkey
        case audio
        case history
        case readAloudVoice = "read_aloud_voice"
        case readAloudHotkey = "read_aloud_hotkey"
        case cleanupHotkey = "cleanup_hotkey"
        case cleanup
        case readAloud = "read_aloud"
    }
}

// MARK: - Hotkey config (shared schema)

struct HotkeyConfig: Codable, Equatable {
    var keyCode: Int
    var modifiers: [String]

    static let defaultReadAloud = HotkeyConfig(keyCode: 15, modifiers: ["option"])  // ⌥R
    static let defaultCleanSelection = HotkeyConfig(keyCode: 8, modifiers: ["option"])  // ⌥C

    enum CodingKeys: String, CodingKey {
        case keyCode = "key_code"
        case modifiers
    }
}

// MARK: - Settings Change Notifications

extension Notification.Name {
    static let transcriptionProviderChanged = Notification.Name("transcriptionProviderChanged")
    static let inputDeviceChanged = Notification.Name("inputDeviceChanged")
    static let hotkeyChanged = Notification.Name("hotkeyChanged")
    static let hotkeySettingsChanged = Notification.Name("hotkeySettingsChanged")
    static let hotkeyCaptureBegan = Notification.Name("hotkeyCaptureBegan")
    static let hotkeyCaptureEnded = Notification.Name("hotkeyCaptureEnded")
    static let historyMaxEntriesChanged = Notification.Name("historyMaxEntriesChanged")
    static let readAloudPlaybackRateChanged = Notification.Name("readAloudPlaybackRateChanged")
}

// MARK: - Settings Manager

class SettingsManager: ObservableObject {

    // MARK: - Published Properties

    @Published var transcriptionProviderID: String = "fluidaudio.parakeet.v3"
    @Published var fluidAudio: FluidAudioSettings = .init()

    /// `nil` = follow the system default input device.
    @Published var inputDeviceUID: String?

    @Published var hotkeyKeyCode: Int = 37  // L key
    @Published var hotkeyModifiers: [String] = ["option"]
    @Published var speechModelStatus = SpeechModelStatus.loading(retryHint: false)
    @Published var historyMaxEntries: Int = HistoryManager.defaultMaxEntries
    @Published private(set) var readAloudVoice: ReadAloudVoice = .kokoro
    @Published var readAloudHotkey: HotkeyConfig = .defaultReadAloud
    @Published private(set) var readAloudSettings = ReadAloudSettings()
    @Published var cleanupHotkey: HotkeyConfig = .defaultCleanSelection
    /// An edited cleanup prompt; `nil` means the built-in one.
    @Published var customCleanupPrompt: String?
    @Published var cleanDictation = false
    @Published private(set) var cleanupBaseURL: String?
    @Published private(set) var cleanupModel: String?
    /// Goes up on every reset, so Settings can drop unsaved edits.
    @Published private(set) var resetCount = 0

    // MARK: - Properties

    let configFileURL: URL
    private let logger = Logger()

    // MARK: - Initialization

    init() {
        let appSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!.appendingPathComponent("uttr")
        configFileURL = appSupportURL.appendingPathComponent("settings.yaml")
        logger.log("Using config file at: \(configFileURL.path)", level: .debug)
        loadSettings()
    }

    // MARK: - Load / Save

    func loadSettings() {
        logger.log("Loading settings from: \(configFileURL.path)", level: .debug)

        if FileManager.default.fileExists(atPath: configFileURL.path) {
            do {
                let data = try Data(contentsOf: configFileURL)
                if let yamlString = String(data: data, encoding: .utf8) {
                    try parseYAMLSettings(yamlString)
                    logger.log("Settings loaded successfully", level: .debug)
                }
            } catch {
                logger.logError(error, context: "Failed to load settings")
                setDefaultSettings()
            }
        } else {
            logger.log("No settings file found, creating defaults", level: .debug)
            setDefaultSettings()
            saveSettings()
        }
    }

    func saveSettings() {
        logger.log("Saving settings to: \(configFileURL.path)", level: .debug)

        do {
            let config = SerializedAppConfig(
                provider: transcriptionProviderID,
                fluidAudio: fluidAudio,
                hotkey: HotkeyConfig(keyCode: hotkeyKeyCode, modifiers: hotkeyModifiers),
                audio: AudioSettings(inputDeviceUID: inputDeviceUID),
                history: HistorySettings(maxEntries: historyMaxEntries),
                readAloudVoice: readAloudVoice.id,
                readAloudHotkey: readAloudHotkey,
                cleanupHotkey: cleanupHotkey,
                cleanup: CleanupSettings(prompt: customCleanupPrompt, cleanDictation: cleanDictation, baseURL: cleanupBaseURL, model: cleanupModel),
                readAloud: readAloudSettings
            )

            let encoder = YAMLEncoder()
            let yamlContent = try encoder.encode(config)

            let configDir = configFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

            try yamlContent.write(to: configFileURL, atomically: true, encoding: .utf8)
            logger.log("Settings saved successfully", level: .info)
        } catch {
            logger.logError(error, context: "Failed to save settings")
        }
    }

    // MARK: - Update Methods

    func updateTranscriptionProvider(_ providerID: String) {
        transcriptionProviderID = providerID
        NotificationCenter.default.post(name: .transcriptionProviderChanged, object: self)
        logger.log("Transcription provider changed to: \(providerID)", level: .info)
        saveSettings()
    }

    /// - Parameter uid: Core Audio device UID, or `nil` to follow the system default.
    func updateInputDevice(_ uid: String?) {
        inputDeviceUID = uid
        NotificationCenter.default.post(name: .inputDeviceChanged, object: self)
        logger.log("Input device changed to: \(uid ?? "system default")", level: .info)
        saveSettings()
    }

    func updateHotkey(_ hotkey: HotkeyConfig, for action: HotkeyAction) {
        switch action {
        case .record:
            hotkeyKeyCode = hotkey.keyCode
            hotkeyModifiers = hotkey.modifiers
        case .readAloud:
            readAloudHotkey = hotkey
        case .cleanSelection:
            cleanupHotkey = hotkey
        }
        NotificationCenter.default.post(name: .hotkeyChanged, object: self)
        logger.log("\(action.title) hotkey changed", level: .info)
        saveSettings()
    }

    func updateReadAloudVoice(_ voice: ReadAloudVoice) {
        guard readAloudVoice != voice else { return }
        readAloudVoice = voice
        saveSettings()
    }

    func updateReadAloudPlaybackRate(_ rate: Double) {
        let updated = ReadAloudSettings(playbackRate: rate)
        guard updated.playbackRate != readAloudSettings.playbackRate else { return }
        readAloudSettings = updated
        saveSettings()
        NotificationCenter.default.post(name: .readAloudPlaybackRateChanged, object: self)
    }

    /// Saving the built-in text, or an empty prompt, goes back to the built-in prompt.
    func updateCleanupPrompt(_ prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        customCleanupPrompt = trimmed.isEmpty || trimmed == CleanupPrompt.standard ? nil : trimmed
        logger.log(customCleanupPrompt == nil ? "Cleanup prompt reset to default" : "Cleanup prompt changed", level: .info)
        saveSettings()
    }

    var cleanupPrompt: String { customCleanupPrompt ?? CleanupPrompt.standard }

    func updateCleanupModel(_ model: String?) {
        cleanupModel = model
        saveSettings()
    }

    /// An empty address clears the setting. Throws, saving nothing, when it isn't a local server.
    func updateCleanupBaseURL(_ address: String) throws {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = trimmed.isEmpty ? nil : trimmed
        if updated != nil { _ = try LocalCleanupClient(baseURL: updated) }
        guard updated != cleanupBaseURL else { return }
        cleanupBaseURL = updated
        logger.log("Cleanup server address \(updated == nil ? "cleared" : "changed")", level: .info)
        saveSettings()
    }

    func updateCleanDictation(_ enabled: Bool) {
        cleanDictation = enabled
        logger.log("Dictation cleanup \(enabled ? "enabled" : "disabled")", level: .info)
        saveSettings()
    }

    func updateHistoryMaxEntries(_ count: Int) {
        historyMaxEntries = max(1, count)
        NotificationCenter.default.post(name: .historyMaxEntriesChanged, object: self)
        logger.log("History limit changed to \(historyMaxEntries)", level: .info)
        saveSettings()
    }

    /// Notifies only about values that changed: a provider change reloads the speech model.
    func resetToDefaults() {
        let hotkeys = HotkeyAction.allCases.map { hotkey(for: $0) }
        let (provider, device, entries, rate) =
            (transcriptionProviderID, inputDeviceUID, historyMaxEntries, readAloudSettings.playbackRate)
        setDefaultSettings()
        saveSettings()
        resetCount += 1

        var changes: [Notification.Name] = []
        if transcriptionProviderID != provider { changes.append(.transcriptionProviderChanged) }
        if inputDeviceUID != device { changes.append(.inputDeviceChanged) }
        if HotkeyAction.allCases.map({ hotkey(for: $0) }) != hotkeys { changes.append(.hotkeyChanged) }
        if historyMaxEntries != entries { changes.append(.historyMaxEntriesChanged) }
        if readAloudSettings.playbackRate != rate { changes.append(.readAloudPlaybackRateChanged) }
        changes.forEach { NotificationCenter.default.post(name: $0, object: self) }
    }

    // MARK: - Utility

    var recordingHotkey: HotkeyConfig {
        HotkeyConfig(keyCode: hotkeyKeyCode, modifiers: hotkeyModifiers)
    }

    func hotkey(for action: HotkeyAction) -> HotkeyConfig {
        switch action {
        case .record: return recordingHotkey
        case .readAloud: return readAloudHotkey
        case .cleanSelection: return cleanupHotkey
        }
    }

    /// The other action whose shortcut is already `hotkey`, whatever order its
    /// modifiers were stored in.
    func action(using hotkey: HotkeyConfig, otherThan action: HotkeyAction) -> HotkeyAction? {
        HotkeyAction.allCases.first { other in
            let existing = self.hotkey(for: other)
            return other != action && existing.keyCode == hotkey.keyCode
                && Set(existing.modifiers) == Set(hotkey.modifiers)
        }
    }

    func getHotkeyDisplayString() -> String {
        displayString(for: recordingHotkey)
    }

    func displayString(for hotkey: HotkeyConfig) -> String {
        var display = ""
        if hotkey.modifiers.contains("command") { display += "⌘" }
        if hotkey.modifiers.contains("shift")   { display += "⇧" }
        if hotkey.modifiers.contains("option")  { display += "⌥" }
        if hotkey.modifiers.contains("control") { display += "⌃" }
        display += keyCodeToCharacter(hotkey.keyCode)
        return display
    }

    // MARK: - Private

    private func parseYAMLSettings(_ yamlString: String) throws {
        let decoder = YAMLDecoder()
        guard let config = try? decoder.decode(SerializedAppConfig.self, from: yamlString) else {
            logger.log("Unrecognized settings format, applying defaults", level: .info)
            setDefaultSettings()
            return
        }
        transcriptionProviderID = config.provider
        fluidAudio = config.fluidAudio
        hotkeyKeyCode = config.hotkey.keyCode
        hotkeyModifiers = config.hotkey.modifiers
        inputDeviceUID = config.audio?.inputDeviceUID
        historyMaxEntries = max(1, config.history?.maxEntries ?? HistoryManager.defaultMaxEntries)
        readAloudVoice = ReadAloudVoice(id: config.readAloudVoice)
        readAloudHotkey = config.readAloudHotkey ?? .defaultReadAloud
        readAloudSettings = config.readAloud ?? ReadAloudSettings()
        cleanupHotkey = config.cleanupHotkey ?? .defaultCleanSelection
        cleanupBaseURL = config.cleanup?.baseURL
        cleanupModel = config.cleanup?.model
        customCleanupPrompt = config.cleanup?.prompt
        cleanDictation = config.cleanup?.cleanDictation ?? false
        if transcriptionProviderID == "python.whisper" {
            transcriptionProviderID = "fluidaudio.parakeet.v3"
            saveSettings()
        }
    }

    private func setDefaultSettings() {
        transcriptionProviderID = "fluidaudio.parakeet.v3"
        fluidAudio = FluidAudioSettings()
        hotkeyKeyCode = 37
        hotkeyModifiers = ["option"]
        inputDeviceUID = nil
        historyMaxEntries = HistoryManager.defaultMaxEntries
        readAloudVoice = .kokoro
        readAloudHotkey = .defaultReadAloud
        readAloudSettings = ReadAloudSettings()
        cleanupHotkey = .defaultCleanSelection
        customCleanupPrompt = nil
        cleanupBaseURL = nil
        cleanupModel = nil
        cleanDictation = false
        logger.log("Default settings applied", level: .info)
    }

    private func keyCodeToCharacter(_ keyCode: Int) -> String {
        switch keyCode {
        case 0: return "A";  case 1: return "S";  case 2: return "D";  case 3: return "F"
        case 4: return "H";  case 5: return "G";  case 6: return "Z";  case 7: return "X"
        case 8: return "C";  case 9: return "V";  case 11: return "B"; case 12: return "Q"
        case 13: return "W"; case 14: return "E"; case 15: return "R"; case 16: return "Y"
        case 17: return "T"; case 31: return "O"; case 32: return "U"; case 34: return "I"
        case 35: return "P"; case 37: return "L"; case 38: return "J"; case 40: return "K"
        case 45: return "N"; case 46: return "M"
        case 18: return "1"; case 19: return "2"; case 20: return "3"; case 21: return "4"
        case 22: return "6"; case 23: return "5"; case 25: return "9"; case 26: return "7"
        case 28: return "8"; case 29: return "0"
        case 24: return "="; case 27: return "-"; case 30: return "]"; case 33: return "["
        case 39: return "'"; case 41: return ";"; case 42: return "\\"
        case 43: return ","; case 44: return "/"; case 47: return "."; case 50: return "`"
        case 49: return "Space"; case 36: return "↵"; case 48: return "⇥"
        case 51: return "⌫";    case 53: return "⎋"; case 117: return "⌦"
        default: return "?"
        }
    }
}

