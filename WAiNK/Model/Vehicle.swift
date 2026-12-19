import Foundation
import SwiftUI
import UIKit

/// What Claude returns for a photo (decoded from the JSON schema in ClaudeClient).
struct VehicleID: Codable {
    var vehicleFound: Bool
    var make: String
    var model: String
    var year: Int
    var logoSlug: String
    var bodyType: String
    var era: String
    var seats: Int
    var storage: String
    var bodyCondition: String
    var keyless: Bool
    var luxuryTier: String
    var sellValueUsd: Int
    var costToRegisterUsd: Int
    var speed: Int
    var acceleration: Int
    var asphaltHandling: Int
    var offroadHandling: Int
    var strength: Int
    var specialist: String
    var confidence: Double
}

enum Access: String, Codable {
    case locked = "LOCKED", unlocked = "UNLOCKED", keyCloner = "KEY CLONER"
}

enum Security: String, Codable {
    case alarmed = "ALARMED", none = "NONE"
}

enum Tracker: String, Codable {
    case none = "NONE", standard = "STANDARD", advanced = "ADVANCED"
}

/// One scanned vehicle: the card the app shows and keeps in the garage.
struct VehicleCard: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var make: String
    var model: String
    var year: Int
    var logoSlug: String
    var access: Access
    var security: Security
    var tracker: Tracker
    var sellValue: Int
    var registerCost: Int
    var speed: Int
    var acceleration: Int
    var asphalt: Int
    var offroad: Int
    var strength: Int
    var type: String
    var era: String
    var seats: Int
    var storage: String
    var condition: String
    var specialist: String
    var thumbnail: String?

    /// "'84 REBEL", or just "REBEL" with the year switched off.
    func title(year showYear: Bool = true) -> String {
        let name = model.uppercased()
        guard showYear, year > 1885 else { return name }
        return String(format: "'%02d ", year % 100) + name
    }

    var rating: Int { speed + acceleration + asphalt + offroad + strength }

    static func dollars(_ v: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return "$" + (f.string(from: NSNumber(value: v)) ?? "\(v)")
    }

    /// Builds a card from Claude's answer. ACCESS, SECURITY and TRACKER describe one particular
    /// parked car, which no photo can show, so they are rolled here, weighted by the car's class.
    init(scan ident: VehicleID) {
        var rng = SystemRandomNumberGenerator()
        func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &rng) < p }

        let tier = ident.luxuryTier.uppercased()
        let tierLevel: Int = ["ECONOMY": 0, "STANDARD": 1, "PREMIUM": 2, "LUXURY": 3, "EXOTIC": 4][tier] ?? 1
        let old = ident.year > 0 && ident.year < 1995

        if ident.keyless {
            access = .keyCloner
        } else {
            access = chance(old ? 0.22 : 0.12) ? .unlocked : .locked
        }

        let alarmOdds = [0.35, 0.55, 0.8, 0.95, 1.0][tierLevel] - (old ? 0.15 : 0)
        security = chance(alarmOdds) ? .alarmed : .none

        switch tierLevel {
        case 0: tracker = chance(0.1) ? .standard : .none
        case 1: tracker = chance(0.25) ? .standard : .none
        case 2: tracker = chance(0.6) ? .standard : (chance(0.3) ? .advanced : .none)
        case 3: tracker = chance(0.55) ? .advanced : .standard
        default: tracker = .advanced
        }
        if old && tracker == .advanced { tracker = .standard }

        make = ident.make
        model = ident.model
        year = ident.year
        logoSlug = ident.logoSlug
        sellValue = max(0, ident.sellValueUsd)
        registerCost = max(0, ident.costToRegisterUsd)
        speed = Self.clamp(ident.speed)
        acceleration = Self.clamp(ident.acceleration)
        asphalt = Self.clamp(ident.asphaltHandling)
        offroad = Self.clamp(ident.offroadHandling)
        strength = Self.clamp(ident.strength)
        type = ident.bodyType
        era = ident.era
        seats = ident.seats
        storage = ident.storage
        condition = ident.bodyCondition
        specialist = ident.specialist
    }

    private static func clamp(_ v: Int) -> Int { min(100, max(0, v)) }
}

/// Real manufacturer -> the in-game parody brand, for the optional "GTA brand names" setting.
enum ParodyBrands {
    static let map: [String: String] = [
        "toyota": "Karin", "lexus": "Emperor", "honda": "Dinka", "acura": "Dinka", "nissan": "Annis",
        "infiniti": "Annis", "mazda": "Annis", "mitsubishi": "Maibatsu", "subaru": "Karin",
        "ford": "Vapid", "lincoln": "Vapid", "chevrolet": "Declasse", "chevy": "Declasse",
        "gmc": "Vapid", "cadillac": "Albany", "buick": "Willard", "oldsmobile": "Albany",
        "dodge": "Bravado", "ram": "Bravado", "chrysler": "Imponte", "pontiac": "Imponte",
        "plymouth": "Imponte", "jeep": "Canis", "hummer": "Mammoth", "bmw": "Übermacht",
        "mercedes-benz": "Benefactor", "mercedes": "Benefactor", "audi": "Obey",
        "volkswagen": "BF", "porsche": "Pfister", "ferrari": "Grotti", "fiat": "Grotti",
        "lamborghini": "Pegassi", "pagani": "Pegassi", "ducati": "Pegassi", "maserati": "Lampadati",
        "alfa-romeo": "Lampadati", "bugatti": "Truffade", "mclaren": "Progen",
        "aston-martin": "Dewbauchee", "bentley": "Enus", "rolls-royce": "Enus", "jaguar": "Ocelot",
        "lotus": "Ocelot", "land-rover": "Gallivanter", "mini": "Weeny", "tesla": "Coil",
        "koenigsegg": "Överflöd", "harley-davidson": "Western", "kawasaki": "Shitzu",
        "yamaha": "Shitzu", "suzuki": "Shitzu", "hyundai": "Kurai", "kia": "Kurai", "volvo": "Vulcar",
    ]

    static func name(for make: String, slug: String) -> String? {
        map[slug.lowercased()] ?? map[make.lowercased()]
    }
}

/// Scanned vehicles, kept in the app's Documents folder.
final class Garage: ObservableObject {
    @Published private(set) var cards: [VehicleCard] = []

    private let dir: URL
    private var file: URL { dir.appendingPathComponent("garage.json") }
    private var thumbs: URL { dir.appendingPathComponent("thumbs", isDirectory: true) }

    init() {
        dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([VehicleCard].self, from: data) {
            cards = saved
        }
    }

    func add(_ card: VehicleCard, thumbnail: Data?) {
        var c = card
        if let thumbnail {
            let name = "\(c.id.uuidString).jpg"
            if (try? thumbnail.write(to: thumbs.appendingPathComponent(name))) != nil {
                c.thumbnail = name
            }
        }
        cards.insert(c, at: 0)
        save()
    }

    func remove(_ card: VehicleCard) {
        if let t = card.thumbnail { try? FileManager.default.removeItem(at: thumbs.appendingPathComponent(t)) }
        cards.removeAll { $0.id == card.id }
        save()
    }

    func image(for card: VehicleCard) -> UIImage? {
        guard let t = card.thumbnail else { return nil }
        return UIImage(contentsOfFile: thumbs.appendingPathComponent(t).path)
    }

    /// How many different make+model combinations have been scanned.
    var uniqueModels: Int {
        Set(cards.map { "\($0.make.lowercased())|\($0.model.lowercased())" }).count
    }

    private func save() {
        if let data = try? JSONEncoder().encode(cards) {
            try? data.write(to: file, options: .atomic)
        }
    }
}
