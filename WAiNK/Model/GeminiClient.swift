import Foundation

enum GeminiError: LocalizedError {
    case noKey, badKey, quota, noModel, unreadable
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .noKey: return "Add a free Gemini API key in Settings."
        case .badKey: return "Your Gemini key was rejected. Check it in Settings."
        case .quota: return "Gemini's free daily limit is used up. Try again tomorrow."
        case .noModel: return "Couldn't find a Gemini model for this key."
        case .unreadable: return "Couldn't read Gemini's answer."
        case .server(let c, let m): return "Gemini error \(c): \(m)"
        }
    }
}

/// Identifies a car with Google's Gemini API (free tier with an AI Studio key).
/// Gemini model names change often, so the newest "Flash" model the key can use is looked up
/// at run time, with Flash-Lite (bigger free daily allowance) as the fallback.
enum GeminiClient {
    private static let base = "https://generativelanguage.googleapis.com/v1beta"
    private static let cacheKey = "waink.geminiModels"

    static func forgetModel() {
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }

    static func identify(jpeg: Data) async throws -> VehicleID {
        guard let key = Keychain.load(Keychain.gemini) else { throw GeminiError.noKey }
        let models = try await candidateModels(key: key)
        var lastError: Error = GeminiError.noModel
        for model in models.prefix(3) {
            do {
                do {
                    return try await generate(model: model, jpeg: jpeg, key: key, fast: true)
                } catch GeminiError.server(400, let msg) where msg.lowercased().contains("think") {
                    // This model doesn't accept the "think less" setting: ask normally.
                    return try await generate(model: model, jpeg: jpeg, key: key, fast: false)
                }
            } catch GeminiError.quota {
                lastError = GeminiError.quota // try the next (e.g. Flash-Lite)
            } catch GeminiError.server(let code, let msg) where code == 404 || code == 400 && msg.lowercased().contains("model") {
                lastError = GeminiError.server(code, msg)
                forgetModel()
            }
        }
        throw lastError
    }

    // MARK: Model choice

    /// Flash models first (newest first), then Flash-Lite. Cached for a day.
    private static func candidateModels(key: String) async throws -> [String] {
        if let cached = UserDefaults.standard.dictionary(forKey: cacheKey),
           let when = cached["date"] as? Date, Date().timeIntervalSince(when) < 86_400,
           let list = cached["models"] as? [String], !list.isEmpty {
            return list
        }
        var req = URLRequest(url: URL(string: "\(base)/models?pageSize=1000")!, timeoutInterval: 30)
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400 || status == 401 || status == 403 { throw GeminiError.badKey }
        guard status == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else { throw GeminiError.noModel }

        let skip = ["image", "tts", "audio", "live", "embedding", "aqa", "thinking", "robotics", "computer"]
        var flash: [(String, Double, Bool)] = [] // name, version, preview
        var lite: [(String, Double, Bool)] = []
        for m in models {
            guard let name = m["name"] as? String,
                  let methods = m["supportedGenerationMethods"] as? [String],
                  methods.contains("generateContent") else { continue }
            let low = name.lowercased()
            guard low.contains("gemini"), low.contains("flash"), !skip.contains(where: { low.contains($0) }) else { continue }
            let preview = low.contains("preview") || low.contains("exp")
            let entry = (name, version(of: low), preview)
            if low.contains("lite") { lite.append(entry) } else { flash.append(entry) }
        }
        func order(_ list: [(String, Double, Bool)]) -> [String] {
            list.sorted { a, b in
                if a.2 != b.2 { return !a.2 } // stable before preview
                return a.1 > b.1
            }.map(\.0)
        }
        let list = Array(order(flash).prefix(2)) + Array(order(lite).prefix(2))
        guard !list.isEmpty else { throw GeminiError.noModel }
        UserDefaults.standard.set(["date": Date(), "models": list], forKey: cacheKey)
        return list
    }

    /// "models/gemini-3.5-flash-001" -> 3.5
    private static func version(of name: String) -> Double {
        guard let r = name.range(of: #"gemini-(\d+(\.\d+)?)"#, options: .regularExpression) else { return 0 }
        return Double(name[r].replacingOccurrences(of: "gemini-", with: "")) ?? 0
    }

    /// The "think as little as possible" setting: a budget of 0 on 2.5 models, the lowest level on 3+.
    private static func thinkingConfig(for model: String) -> [String: Any]? {
        let v = version(of: model.lowercased())
        if v >= 3 { return ["thinkingLevel": "minimal"] }
        if v >= 2.5 { return ["thinkingBudget": 0] }
        return nil
    }

    // MARK: Request

    private static func generate(model: String, jpeg: Data, key: String, fast: Bool) async throws -> VehicleID {
        let path = model.hasPrefix("models/") ? model : "models/\(model)"
        var req = URLRequest(url: URL(string: "\(base)/\(path):generateContent")!, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        let prompt = ClaudeClient.systemPrompt + """


        Reply with one JSON object only, with exactly these keys: vehicle_found (boolean), make, model, \
        year (integer), logo_slug, body_type (one of SEDAN COUPE SPORT SUPER MUSCLE COMPACT SUV OFF-ROAD TRUCK \
        VAN WAGON CONVERTIBLE TRANSPORT MOTORCYCLE OTHER), era, seats (integer), storage (NONE SMALL MEDIUM \
        LARGE HUGE), body_condition (SCRAP POOR AVERAGE GOOD TOP), keyless (boolean), luxury_tier (ECONOMY \
        STANDARD PREMIUM LUXURY EXOTIC), sell_value_usd, cost_to_register_usd, speed, acceleration, \
        asphalt_handling, offroad_handling, strength (integers 0-100), specialist (NONE TUNER LOWRIDERS), \
        confidence (0-1).

        WAiNK it: identify the vehicle closest to the centre of this photo.
        """
        let image: [String: Any] = ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]
        let text: [String: Any] = ["text": prompt]
        let content: [String: Any] = ["role": "user", "parts": [image, text]]
        var config: [String: Any] = ["responseMimeType": "application/json", "temperature": 0.2]
        if fast, let thinking = thinkingConfig(for: model) {
            // Newer Flash models "think" before answering by default, which takes seconds.
            // Spotting a car doesn't need it.
            config["thinkingConfig"] = thinking
        }
        let body: [String: Any] = ["contents": [content], "generationConfig": config]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let err = json?["error"] as? [String: Any]
            let msg = err?["message"] as? String ?? "Unknown error"
            switch status {
            case 401, 403: throw GeminiError.badKey
            case 429: throw GeminiError.quota
            case 400 where msg.lowercased().contains("api key"): throw GeminiError.badKey
            default: throw GeminiError.server(status, msg)
            }
        }
        let parts = ((json?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        var answer = parts.compactMap { $0["text"] as? String }.joined()
        answer = answer.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"),
              let obj = try? JSONSerialization.jsonObject(with: Data(answer[start...end].utf8)) as? [String: Any]
        else { throw GeminiError.unreadable }
        return VehicleID(lenient: obj)
    }
}

extension VehicleID {
    /// Builds a VehicleID from loosely-typed JSON, filling anything missing with neutral values.
    init(lenient o: [String: Any]) {
        func s(_ k: String, _ d: String = "") -> String {
            if let v = o[k] as? String { return v }
            if let v = o[k] { return "\(v)" }
            return d
        }
        func i(_ k: String) -> Int {
            if let v = o[k] as? Int { return v }
            if let v = o[k] as? Double { return Int(v) }
            if let v = o[k] as? String {
                return Int(v.filter { $0.isNumber }) ?? 0
            }
            return 0
        }
        func b(_ k: String) -> Bool {
            if let v = o[k] as? Bool { return v }
            if let v = o[k] as? String { return v.lowercased() == "true" }
            if let v = o[k] as? Int { return v != 0 }
            return false
        }
        let make = s("make")
        self.init(
            vehicleFound: o["vehicle_found"] == nil ? !make.isEmpty : b("vehicle_found"),
            make: make,
            model: s("model"),
            year: i("year"),
            logoSlug: s("logo_slug", make.lowercased().replacingOccurrences(of: " ", with: "-")),
            bodyType: s("body_type", "SEDAN"),
            era: s("era"),
            seats: i("seats"),
            storage: s("storage", "MEDIUM"),
            bodyCondition: s("body_condition", "AVERAGE"),
            keyless: b("keyless"),
            luxuryTier: s("luxury_tier", "STANDARD"),
            sellValueUsd: i("sell_value_usd"),
            costToRegisterUsd: i("cost_to_register_usd"),
            speed: i("speed"),
            acceleration: i("acceleration"),
            asphaltHandling: i("asphalt_handling"),
            offroadHandling: i("offroad_handling"),
            strength: i("strength"),
            specialist: s("specialist", "NONE"),
            confidence: (o["confidence"] as? Double) ?? 0.8
        )
    }
}
