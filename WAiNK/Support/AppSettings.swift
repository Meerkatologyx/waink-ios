import SwiftUI

enum ClaudeModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .opus: return "Claude Opus 5.5"
        case .sonnet: return "Claude Sonnet 5.5"
        case .haiku: return "Claude Haiku 5.5"
        }
    }

    var blurb: String {
        switch self {
        case .opus: return "Most accurate"
        case .sonnet: return "Faster, a bit cheaper"
        case .haiku: return "Fastest and cheapest"
        }
    }
}

enum Recognition: String, CaseIterable, Identifiable {
    case onDevice, gemini, claude
    var id: String { rawValue }
    var title: String {
        switch self {
        case .onDevice: return "On-device"
        case .gemini: return "Gemini"
        case .claude: return "Claude"
        }
    }
}

final class AppSettings: ObservableObject {
    @Published var hasKey: Bool = Keychain.load(Keychain.anthropic) != nil
    @Published var hasGeminiKey: Bool = Keychain.load(Keychain.gemini) != nil

    @Published var model: ClaudeModel {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: "waink.model") }
    }
    @Published var parodyBrands: Bool {
        didSet { UserDefaults.standard.set(parodyBrands, forKey: "waink.parodyBrands") }
    }
    /// How cars are identified. On-device is free and offline (the default).
    @Published var recognition: Recognition {
        didSet { UserDefaults.standard.set(recognition.rawValue, forKey: "waink.recognition") }
    }
    /// On-device mode: ask Gemini (free key) when the phone isn't sure.
    @Published var geminiBackup: Bool {
        didSet { UserDefaults.standard.set(geminiBackup, forKey: "waink.geminiBackup") }
    }

    init() {
        let d = UserDefaults.standard
        model = ClaudeModel(rawValue: d.string(forKey: "waink.model") ?? "") ?? .opus
        parodyBrands = d.bool(forKey: "waink.parodyBrands")
        if let r = d.string(forKey: "waink.recognition"), let rec = Recognition(rawValue: r) {
            recognition = rec
        } else {
            recognition = d.bool(forKey: "waink.useClaude") ? .claude : .onDevice
        }
        geminiBackup = d.object(forKey: "waink.geminiBackup") as? Bool ?? true
    }

    func setKey(_ key: String) {
        Keychain.save(key, account: Keychain.anthropic)
        hasKey = Keychain.load(Keychain.anthropic) != nil
    }

    func clearKey() {
        Keychain.delete(Keychain.anthropic)
        hasKey = false
    }

    func setGeminiKey(_ key: String) {
        Keychain.save(key, account: Keychain.gemini)
        hasGeminiKey = Keychain.load(Keychain.gemini) != nil
        GeminiClient.forgetModel()
    }

    func clearGeminiKey() {
        Keychain.delete(Keychain.gemini)
        hasGeminiKey = false
    }
}
