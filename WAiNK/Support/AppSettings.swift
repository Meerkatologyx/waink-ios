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

final class AppSettings: ObservableObject {
    @Published var hasKey: Bool = Keychain.load(Keychain.anthropic) != nil
    @Published var hasGeminiKey: Bool = Keychain.load(Keychain.gemini) != nil

    @Published var model: ClaudeModel {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: "waink.model") }
    }
    @Published var parodyBrands: Bool {
        didSet { UserDefaults.standard.set(parodyBrands, forKey: "waink.parodyBrands") }
    }

    /// Show the model year ('84) on cards. Off: Gemini isn't asked for it either.
    @Published var showYear: Bool {
        didSet { UserDefaults.standard.set(showYear, forKey: "waink.showYear") }
    }
    // Which recognition methods are switched on (any mix; at least one).
    /// VMMRdb photo classifier: offline, best up to 2020.
    @Published var usePhotoModel: Bool { didSet { save(usePhotoModel, "waink.m.photo") } }
    /// SigLIP name matcher over the US model list: offline, knows newer cars.
    @Published var useNameMatcher: Bool { didSet { save(useNameMatcher, "waink.m.names") } }
    /// Gemini API (free key).
    @Published var useGemini: Bool { didSet { save(useGemini, "waink.m.gemini") } }
    /// Claude API (paid key).
    @Published var useClaude: Bool { didSet { save(useClaude, "waink.m.claude") } }
    /// With an offline method also on: only ask the online ones when the phone isn't sure.
    @Published var onlineOnlyWhenUnsure: Bool { didSet { save(onlineOnlyWhenUnsure, "waink.m.unsure") } }

    var anyOffline: Bool { usePhotoModel || useNameMatcher }
    var anyOnline: Bool { useGemini || useClaude }
    var enabledCount: Int { [usePhotoModel, useNameMatcher, useGemini, useClaude].filter { $0 }.count }
    /// A switched-on online method has no key yet.
    var missingKey: Bool { (useGemini && !hasGeminiKey) || (useClaude && !hasKey) }

    private func save(_ v: Bool, _ k: String) { UserDefaults.standard.set(v, forKey: k) }

    init() {
        let d = UserDefaults.standard
        model = ClaudeModel(rawValue: d.string(forKey: "waink.model") ?? "") ?? .opus
        parodyBrands = d.bool(forKey: "waink.parodyBrands")
        showYear = d.object(forKey: "waink.showYear") as? Bool ?? true
        if d.object(forKey: "waink.m.photo") != nil {
            usePhotoModel = d.bool(forKey: "waink.m.photo")
            useNameMatcher = d.bool(forKey: "waink.m.names")
            useGemini = d.bool(forKey: "waink.m.gemini")
            useClaude = d.bool(forKey: "waink.m.claude")
            onlineOnlyWhenUnsure = d.bool(forKey: "waink.m.unsure")
        } else {
            // Carry over the old single choice (On-device / Gemini / Claude + "ask Gemini when unsure").
            let old = d.string(forKey: "waink.recognition") ?? (d.bool(forKey: "waink.useClaude") ? "claude" : "onDevice")
            let backup = d.object(forKey: "waink.geminiBackup") as? Bool ?? true
            let hasGemini = Keychain.load(Keychain.gemini) != nil
            usePhotoModel = old == "onDevice"
            useNameMatcher = old == "onDevice"
            useGemini = old == "gemini" || (old == "onDevice" && backup && hasGemini)
            useClaude = old == "claude"
            onlineOnlyWhenUnsure = true
        }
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
