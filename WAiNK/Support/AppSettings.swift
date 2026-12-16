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
    @Published var hasKey: Bool = Keychain.load() != nil
    @Published var model: ClaudeModel {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: "waink.model") }
    }
    @Published var parodyBrands: Bool {
        didSet { UserDefaults.standard.set(parodyBrands, forKey: "waink.parodyBrands") }
    }
    /// Off by default: cars are identified on-device for free. On = Claude API (needs a paid key).
    @Published var useClaude: Bool {
        didSet { UserDefaults.standard.set(useClaude, forKey: "waink.useClaude") }
    }

    init() {
        model = ClaudeModel(rawValue: UserDefaults.standard.string(forKey: "waink.model") ?? "") ?? .opus
        parodyBrands = UserDefaults.standard.bool(forKey: "waink.parodyBrands")
        useClaude = UserDefaults.standard.bool(forKey: "waink.useClaude")
    }

    func setKey(_ key: String) {
        Keychain.save(key)
        hasKey = Keychain.load() != nil
    }

    func clearKey() {
        Keychain.delete()
        hasKey = false
    }
}
