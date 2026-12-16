import Foundation

enum ClaudeError: LocalizedError {
    case noKey
    case badKey
    case noCredit(String)
    case busy
    case refused
    case server(Int, String)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .noKey: return "Add your Anthropic API key in Settings to identify cars."
        case .badKey: return "Your API key was rejected. Check it in Settings."
        case .noCredit(let m): return m
        case .busy: return "Claude is busy right now. Try again in a moment."
        case .refused: return "Claude declined to identify this one."
        case .server(let code, let m): return "Error \(code): \(m)"
        case .unreadable: return "Couldn't read Claude's answer. Try again."
        }
    }
}

/// Identifies the car in a photo with the Claude Messages API, called directly over HTTPS.
/// The key comes from the Keychain at call time and is sent only to api.anthropic.com.
enum ClaudeClient {
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let apiVersion = "2026-10-21"
    private static let fallbackBeta = "server-side-fallback-2026-07-01"

    static func identify(jpeg: Data, model: ClaudeModel) async throws -> VehicleID {
        guard let key = Keychain.load() else { throw ClaudeError.noKey }
        do {
            // Opus and Sonnet get server-side refusal fallbacks; Haiku has none.
            return try await send(jpeg: jpeg, model: model, key: key, fallbacks: model != .haiku)
        } catch ClaudeError.server(400, let message) where message.lowercased().contains("fallback") {
            return try await send(jpeg: jpeg, model: model, key: key, fallbacks: false)
        }
    }

    private static func send(jpeg: Data, model: ClaudeModel, key: String, fallbacks: Bool) async throws -> VehicleID {
        let format: [String: Any] = ["type": "json_schema", "schema": schema]
        let outputConfig: [String: Any] = ["effort": "low", "format": format]
        let source: [String: Any] = [
            "type": "base64",
            "media_type": "image/jpeg",
            "data": jpeg.base64EncodedString(),
        ]
        let imageBlock: [String: Any] = ["type": "image", "source": source]
        let textBlock: [String: Any] = [
            "type": "text",
            "text": "WAiNK it: identify the vehicle closest to the centre of this photo.",
        ]
        let message: [String: Any] = ["role": "user", "content": [imageBlock, textBlock]]
        var body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": 8000,
            "system": systemPrompt,
            "output_config": outputConfig,
            "messages": [message],
        ]
        if fallbacks { body["fallbacks"] = "default" }

        var req = URLRequest(url: endpoint, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        if fallbacks { req.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

        guard status == 200 else {
            let err = json?["error"] as? [String: Any]
            let message = err?["message"] as? String ?? String(data: data, encoding: .utf8) ?? "Unknown error"
            switch status {
            case 401, 403: throw ClaudeError.badKey
            case 402: throw ClaudeError.noCredit(message)
            case 429, 500, 529: throw ClaudeError.busy
            case 400 where message.lowercased().contains("credit"): throw ClaudeError.noCredit(message)
            default: throw ClaudeError.server(status, message)
            }
        }

        if (json?["stop_reason"] as? String) == "refusal" { throw ClaudeError.refused }
        let blocks = json?["content"] as? [[String: Any]] ?? []
        guard let text = blocks.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
              let jsonData = text.data(using: .utf8) else { throw ClaudeError.unreadable }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(VehicleID.self, from: jsonData)
        } catch {
            throw ClaudeError.unreadable
        }
    }

    // MARK: Prompt and schema

    private static let systemPrompt = """
    You are the vision engine of WAiNK, a car-scanning phone app modelled on the one in Grand Theft Auto VI. \
    You get one camera photo. Identify the real-world vehicle closest to the centre of the frame as precisely \
    as the photo allows: manufacturer, model and the most likely model year, judged from the body shape, \
    lights, grille, badges, wheels, trim and proportions. Then fill in the card fields.

    If no vehicle is visible, set vehicle_found to false and give every other field a neutral value \
    ("" for text, 0 for numbers, the first option for choices).

    Fields:
    - make: the manufacturer as people write it ("Toyota", "Mercedes-Benz", "Chevrolet").
    - model: the model name without the make or year, as short as it is commonly written ("Hilux", "F-150 Raptor", "911 GT3").
    - year: the most likely model year.
    - logo_slug: the make as a lowercase hyphenated slug ("toyota", "mercedes-benz", "land-rover", "alfa-romeo").
    - body_type: the closest class.
    - era: the decade it was built, then CLASSIC (over 25 years old), RESTORED (an old car that looks restored or mint), \
    MODERN (10 to 25 years old) or CURRENT (under 10 years old). Example: "1980s CLASSIC".
    - seats: its usual seat count. storage: how much it carries.
    - body_condition: from visible paint, rust and dents.
    - keyless: true if this model year normally has keyless entry or push-button start.
    - luxury_tier: ECONOMY, STANDARD, PREMIUM, LUXURY or EXOTIC.
    - sell_value_usd: what a chop-shop fence would pay for it as seen, about 8 to 15 percent of its real \
    private-sale value, rounded to the nearest 5. In-game examples: a 1984 Toyota pickup $1,210, a work van $770, \
    a luxury sedan $9,350, a supercar $23,375.
    - cost_to_register_usd: the fee to get a stolen car clean papers. It follows prestige, not sell value: \
    about $700 to $7,000 for everyday cars, trucks and vans, $3,000 to $15,000 for premium cars, and \
    $20,000 to $90,000 for sports, luxury and exotic cars. Round to the nearest 50.
    - speed, acceleration, asphalt_handling, offroad_handling, strength: 0 to 100, compared with all road vehicles. \
    strength is mass and toughness.
    - specialist: TUNER for Japanese or import tuner cars and modified sport compacts, LOWRIDERS for lowriders and \
    classic American cruisers, otherwise NONE.
    - confidence: 0 to 1, how sure you are of the make and model.
    """

    private static var schema: [String: Any] {
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        func int(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }
        func choice(_ options: [String]) -> [String: Any] { ["type": "string", "enum": options] }

        let props: [String: Any] = [
            "vehicle_found": ["type": "boolean"],
            "make": str("Manufacturer"),
            "model": str("Model name without make or year"),
            "year": int("Most likely model year"),
            "logo_slug": str("Lowercase hyphenated make slug"),
            "body_type": choice(["SEDAN", "COUPE", "SPORT", "SUPER", "MUSCLE", "COMPACT", "SUV", "OFF-ROAD",
                                 "TRUCK", "VAN", "WAGON", "CONVERTIBLE", "TRANSPORT", "MOTORCYCLE", "OTHER"]),
            "era": str("Decade plus CLASSIC, RESTORED, MODERN or CURRENT"),
            "seats": int("Usual seat count"),
            "storage": choice(["NONE", "SMALL", "MEDIUM", "LARGE", "HUGE"]),
            "body_condition": choice(["SCRAP", "POOR", "AVERAGE", "GOOD", "TOP"]),
            "keyless": ["type": "boolean"],
            "luxury_tier": choice(["ECONOMY", "STANDARD", "PREMIUM", "LUXURY", "EXOTIC"]),
            "sell_value_usd": int("Chop-shop fence price"),
            "cost_to_register_usd": int("Registration fee"),
            "speed": int("0-100"),
            "acceleration": int("0-100"),
            "asphalt_handling": int("0-100"),
            "offroad_handling": int("0-100"),
            "strength": int("0-100"),
            "specialist": choice(["NONE", "TUNER", "LOWRIDERS"]),
            "confidence": ["type": "number"],
        ]
        return [
            "type": "object",
            "additionalProperties": false,
            "required": Array(props.keys).sorted(),
            "properties": props,
        ]
    }
}
