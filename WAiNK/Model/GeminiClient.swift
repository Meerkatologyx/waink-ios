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
///
/// Built for speed: Gemini only names the car (make, model, year, body: a few dozen tokens),
/// with thinking turned down, and the phone fills in the card's stats and prices offline, the
/// same way it does for on-device scans. Flash goes first; Flash-Lite is only the fallback.
enum GeminiClient {
    private static let base = "https://generativelanguage.googleapis.com/v1beta"
    private static let cacheKey = "waink.geminiModels.v3"
    private static let blockedKey = "waink.geminiBlocked"   // model -> date its daily limit ran out
    private static let slowKey = "waink.geminiNoFastMode"   // models that reject the thinking setting

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: c)
    }()

    static func forgetModel() {
        UserDefaults.standard.removeObject(forKey: cacheKey)
        UserDefaults.standard.removeObject(forKey: blockedKey)
        UserDefaults.standard.removeObject(forKey: slowKey)
    }

    /// Opens the connection to Google ahead of time (called when a hold starts), so the
    /// scan's request doesn't also pay for DNS + TLS setup.
    static func warmUp() {
        guard let key = Keychain.load(Keychain.gemini) else { return }
        Task.detached(priority: .utility) {
            if let model = try? await candidateModels(key: key).first {
                var req = URLRequest(url: URL(string: "\(base)/\(path(model))")!)
                req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
                _ = try? await session.data(for: req)
            }
        }
    }

    static func identify(jpeg: Data, year: Bool = true) async throws -> VehicleID {
        guard let key = Keychain.load(Keychain.gemini) else { throw GeminiError.noKey }
        let models = try await candidateModels(key: key)
        let usable = models.filter { !isBlocked($0) }
        var lastError: Error = usable.isEmpty ? GeminiError.quota : GeminiError.noModel
        for model in usable.prefix(3) {
            do {
                let fast = !noFastMode.contains(model)
                do {
                    return try await generate(model: model, jpeg: jpeg, key: key, fast: fast, year: year)
                } catch GeminiError.server(400, let msg) where fast && msg.lowercased().contains("think") {
                    // This model doesn't take the "think less" setting: remember, and ask normally.
                    noFastMode.insert(model)
                    return try await generate(model: model, jpeg: jpeg, key: key, fast: false, year: year)
                }
            } catch GeminiError.quota {
                block(model) // skip it for the rest of the day instead of paying for a failed call each scan
                lastError = GeminiError.quota
            } catch GeminiError.server(let code, let msg) where code == 404 || code == 400 && msg.lowercased().contains("model") {
                lastError = GeminiError.server(code, msg)
                UserDefaults.standard.removeObject(forKey: cacheKey)
            }
        }
        throw lastError
    }

    // MARK: Remembering what works

    private static var noFastMode: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: slowKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: slowKey) }
    }

    private static func block(_ model: String) {
        var d = UserDefaults.standard.dictionary(forKey: blockedKey) ?? [:]
        d[model] = Date()
        UserDefaults.standard.set(d, forKey: blockedKey)
    }

    /// Free-tier limits reset daily (midnight Pacific); retry a blocked model after 6 hours.
    private static func isBlocked(_ model: String) -> Bool {
        guard let when = (UserDefaults.standard.dictionary(forKey: blockedKey)?[model]) as? Date else { return false }
        return Date().timeIntervalSince(when) < 6 * 3600
    }

    // MARK: Model choice

    /// Flash first (newest stable), Flash-Lite only as the fallback when Flash is out of free quota
    /// (Lite is faster but noticeably worse at telling similar cars apart). Cached for a day.
    private static func candidateModels(key: String) async throws -> [String] {
        if let cached = UserDefaults.standard.dictionary(forKey: cacheKey),
           let when = cached["date"] as? Date, Date().timeIntervalSince(when) < 86_400,
           let list = cached["models"] as? [String], !list.isEmpty {
            return list
        }
        var req = URLRequest(url: URL(string: "\(base)/models?pageSize=1000")!)
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let (data, resp) = try await session.data(for: req)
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
        let list = Array(order(flash).prefix(2)) + Array(order(lite).prefix(1))
        guard !list.isEmpty else { throw GeminiError.noModel }
        UserDefaults.standard.set(["date": Date(), "models": list], forKey: cacheKey)
        return list
    }

    private static func path(_ model: String) -> String {
        model.hasPrefix("models/") ? model : "models/\(model)"
    }

    /// "models/gemini-3.5-flash-001" -> 3.5
    private static func version(of name: String) -> Double {
        guard let r = name.range(of: #"gemini-(\d+(\.\d+)?)"#, options: .regularExpression) else { return 0 }
        return Double(name[r].replacingOccurrences(of: "gemini-", with: "")) ?? 0
    }

    /// The "think briefly" setting: a small budget on 2.5 models, the "low" level on 3+. (Turning
    /// thinking off entirely made it noticeably worse at telling similar cars apart.)
    private static func thinkingConfig(for model: String) -> [String: Any]? {
        let v = version(of: model.lowercased())
        if v >= 3 { return ["thinkingLevel": "low"] }
        if v >= 2.5 { return ["thinkingBudget": 512] }
        return nil
    }

    // MARK: Request

    private static let bodies = ["SEDAN", "COUPE", "SPORT", "SUPER", "MUSCLE", "COMPACT", "SUV", "OFF-ROAD",
                                 "TRUCK", "VAN", "WAGON", "CONVERTIBLE", "MOTORCYCLE", "OTHER"]

    private static let prompt = """
    Identify the vehicle closest to the centre of this photo: its real make, model and most likely \
    model year (from the generation's styling). Use the common US name for the model, without trim. \
    If there is no vehicle, set found to false.
    """

    private static let promptNoYear = """
    Identify the vehicle closest to the centre of this photo: its real make and model. \
    Use the common US name for the model, without trim. If there is no vehicle, set found to false.
    """

    private static func generate(model: String, jpeg: Data, key: String, fast: Bool, year askYear: Bool) async throws -> VehicleID {
        var req = URLRequest(url: URL(string: "\(base)/\(path(model)):generateContent")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        // With the year switched off, Gemini isn't asked to work it out at all.
        var properties: [String: Any] = [
            "found": ["type": "BOOLEAN"],
            "make": ["type": "STRING"],
            "model": ["type": "STRING"],
            "body": ["type": "STRING", "enum": bodies],
        ]
        var fields = ["found", "make", "model", "body"]
        if askYear {
            properties["year"] = ["type": "INTEGER"]
            fields.insert("year", at: 3)
        }
        let schema: [String: Any] = [
            "type": "OBJECT",
            "properties": properties,
            "required": fields,
            "propertyOrdering": fields,
        ]
        var config: [String: Any] = [
            "responseMimeType": "application/json",
            "responseSchema": schema,
            "temperature": 0.1,
            "maxOutputTokens": 1200,
        ]
        if fast, let thinking = thinkingConfig(for: model) {
            config["thinkingConfig"] = thinking // naming a car doesn't need seconds of thinking
        }
        let image: [String: Any] = ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]
        let content: [String: Any] = ["role": "user", "parts": [image, ["text": askYear ? prompt : promptNoYear]]]
        let body: [String: Any] = ["contents": [content], "generationConfig": config]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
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
        var answer = parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
        answer = answer.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"),
              let obj = try? JSONSerialization.jsonObject(with: Data(answer[start...end].utf8)) as? [String: Any]
        else { throw GeminiError.unreadable }

        let make = (obj["make"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let name = (obj["model"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let found = (obj["found"] as? Bool ?? !make.isEmpty) && !make.isEmpty
        // No year asked for: 0 (the card's stats then use a typical-age car).
        let year = askYear ? (obj["year"] as? Int) ?? (obj["year"] as? Double).map(Int.init) ?? Calendar.current.component(.year, from: Date()) : 0
        let guess = CarRecognizer.Guess(make: make, model: name, year: year,
                                        body: obj["body"] as? String ?? "", confidence: 0.9)
        var id = CarFacts.vehicle(from: guess)
        id.vehicleFound = found
        return id
    }
}
