import Foundation

/// Fills in the rest of a WAiNK card offline, from the make, model and year:
/// class, era, stats, a fence price and a registration fee. Values are game-style
/// estimates from brand tier, body type and age, not real market data.
enum CarFacts {
    static let currentYear = Calendar.current.component(.year, from: Date())

    // MARK: Brand tiers (0 economy ... 4 exotic)

    private static let tierByMake: [String: Int] = [
        "kia": 0, "hyundai": 0, "daewoo": 0, "geo": 0, "suzuki": 0, "daihatsu": 0, "smart": 0,
        "scion": 0, "saturn": 0, "fiat": 0, "eagle": 0, "isuzu": 0, "mitsubishi": 0, "renault": 0,
        "peugeot": 0, "citroen": 0, "opel": 0, "holden": 1, "rambler": 0, "willys": 1,
        "toyota": 1, "honda": 1, "nissan": 1, "datsun": 1, "mazda": 1, "subaru": 1, "ford": 1,
        "chevrolet": 1, "dodge": 1, "ram": 1, "chrysler": 1, "jeep": 1, "gmc": 1, "buick": 1,
        "pontiac": 1, "oldsmobile": 1, "plymouth": 1, "mercury": 1, "volkswagen": 1, "saab": 1,
        "mini": 1, "amc": 1, "studebaker": 1, "packard": 2, "triumph": 1, "mg": 1, "sunbeam": 1,
        "am general": 2, "polaris": 1, "can-am": 1, "blakely": 1, "bradley": 1,
        "acura": 2, "lexus": 2, "infiniti": 2, "cadillac": 2, "lincoln": 2, "genesis": 2, "volvo": 2,
        "mercedes-benz": 2, "bmw": 2, "audi": 2, "alfa romeo": 2, "hummer": 2, "tesla": 2, "lotus": 3,
        "jaguar": 3, "land rover": 3, "porsche": 3, "maserati": 3, "fisker": 3,
        "bentley": 3, "rolls-royce": 3, "maybach": 3,
        "aston martin": 4, "ferrari": 4, "lamborghini": 4, "mclaren": 4, "bugatti": 4, "spyker": 4,
    ]

    /// Model-level exceptions: (keyword, tier, body).
    private static let special: [(String, Int, String)] = [
        ("corvette", 3, "SPORT"), ("viper", 3, "SUPER"), ("nsx", 4, "SUPER"), ("r8", 4, "SUPER"),
        ("gt-r", 3, "SPORT"), ("gtr", 3, "SPORT"), ("ford gt", 4, "SUPER"), ("sls", 4, "SUPER"),
        ("amg gt", 4, "SUPER"), ("i8", 3, "SUPER"), ("lfa", 4, "SUPER"), ("model s", 3, "SEDAN"),
        ("model x", 3, "SUV"), ("911", 3, "SPORT"), ("escalade", 3, "SUV"), ("range rover", 3, "SUV"),
        ("g-class", 3, "SUV"), ("g500", 3, "SUV"), ("g550", 3, "SUV"), ("s-class", 3, "SEDAN"),
        ("s550", 3, "SEDAN"), ("s600", 3, "SEDAN"), ("7 series", 3, "SEDAN"), ("a8", 3, "SEDAN"),
        ("ls460", 3, "SEDAN"), ("ls 460", 3, "SEDAN"), ("land cruiser", 2, "SUV"), ("landcruiser", 2, "SUV"),
    ]

    private static let words: [(String, [String])] = [
        ("TRUCK", ["f150", "f-150", "f250", "f-250", "f350", "f-350", "silverado", "sierra", "tacoma", "tundra",
                   "ranger", "frontier", "titan", "colorado", "canyon", "s10", "s-10", "dakota", "ridgeline",
                   "pickup", "hilux", "c1500", "c2500", "k1500", "k2500", "c10", "k10", "el camino", "avalanche",
                   "t100", "1-ton", "d150", "d250", "ram 1500", "ram 2500", "1500", "2500", "3500", "h3t",
                   "gladiator", "raptor", "b2300", "b3000", "b4000", "hardbody", "sport trac", "baja"]),
        ("SUV", ["explorer", "expedition", "escape", "edge", "flex", "bronco", "tahoe", "suburban", "blazer",
                 "trailblazer", "equinox", "traverse", "yukon", "acadia", "terrain", "envoy", "jimmy", "durango",
                 "journey", "nitro", "4runner", "highlander", "rav4", "rav 4", "sequoia", "fj", "venza", "pilot",
                 "cr-v", "crv", "hr-v", "hrv", "element", "passport", "pathfinder", "xterra", "armada", "rogue",
                 "murano", "juke", "cherokee", "wrangler", "liberty", "compass", "patriot", "commander",
                 "renegade", "cj", "forester", "tribeca", "cx-5", "cx5", "cx-7", "cx7", "cx-9", "cx9", "tucson",
                 "santa fe", "sorento", "sportage", "x1", "x3", "x5", "x6", "q3", "q5", "q7", "ml", "gl", "gle",
                 "glk", "gla", "rx", "gx", "lx", "qx", "mdx", "rdx", "srx", "xt5", "navigator", "mkx", "mkt",
                 "discovery", "lr2", "lr3", "lr4", "defender", "freelander", "h1", "h2", "h3", "hummer",
                 "cayenne", "macan", "xc60", "xc70", "xc90", "touareg", "tiguan", "outlander", "montero",
                 "endeavor", "trooper", "rodeo", "sidekick", "vitara", "tracker", "captiva", "envision",
                 "enclave", "encore", "rendezvous", "kicks", "countryman", "bentayga", "urus", "levante",
                 "f-pace", "e-pace", "mariner", "mountaineer", "aviator", "kona", "soul", "telluride",
                 "palisade", "ascent", "crosstrek", "trax", "c-hr", "fortuner", "jeep", "hmmvw", "scout"]),
        ("VAN", ["sienna", "odyssey", "caravan", "town & country", "town and country", "quest", "sedona",
                 "previa", "express", "savana", "econoline", "e150", "e-150", "e250", "e350", "transit",
                 "sprinter", "astro", "safari", "windstar", "freestar", "montana", "venture", "uplander",
                 "aerostar", "vanagon", "routan", "hiace", "metris", "promaster", "nv200", "mpv", "van",
                 "lumina apv", "silhouette", "voyager", "pacifica", "entourage", "villager", "bus"]),
        ("MUSCLE", ["camaro", "mustang", "challenger", "charger", "chevelle", "nova", "gto", "firebird",
                    "trans am", "cuda", "barracuda", "road runner", "roadrunner", "monte carlo", "cutlass",
                    "442", "torino", "javelin", "amx", "judge", "super bee", "coronet", "skylark", "gsx",
                    "fairlane", "galaxie", "bel air", "belair", "impala ss", "grand national", "chevelle ss"]),
        ("SPORT", ["supra", "350z", "370z", "300zx", "240z", "260z", "280z", "rx-7", "rx7", "rx-8", "rx8",
                   "s2000", "integra", "rsx", "prelude", "m3", "m4", "m5", "m6", "rs4", "rs5", "rs6", "tt",
                   "wrx", "sti", "evolution", "lancer evolution", "3000gt", "eclipse", "celica", "mr2", "86",
                   "fr-s", "frs", "brz", "cayman", "boxster", "z4", "slk", "sl", "sl500", "sl550", "elise",
                   "exige", "evora", "gallardo", "huracan", "aventador", "murcielago", "diablo", "f430",
                   "458", "488", "california", "vantage", "db9", "db11", "dbs", "vanquish", "570s", "650s",
                   "720s", "mp4", "veyron", "chiron", "c8", "gt", "srt", "type r", "si", "genesis coupe",
                   "stingray", "solstice", "sky", "crossfire", "300m", "maxima"]),
        ("CONVERTIBLE", ["miata", "mx-5", "mx5", "spider", "spyder", "roadster", "cabrio", "cabriolet"]),
        ("COMPACT", ["fit", "yaris", "echo", "aveo", "sonic", "spark", "fiesta", "versa", "rio", "accent",
                     "fortwo", "golf", "rabbit", "beetle", "mazda2", "mazda3", "matrix", "xb", "xa", "iq",
                     "prius c", "500", "metro", "swift", "cooper", "cube", "tercel", "starlet", "civic",
                     "corolla", "sentra", "focus", "cobalt", "cavalier", "neon", "escort", "elantra", "forte",
                     "golf gti", "gti", "jetta", "impreza", "lancer", "mirage", "insight", "prius", "leaf",
                     "volt", "bolt", "i3", "paseo", "del sol", "crx", "sx4", "aerio", "spectra", "kizashi",
                     "caliber", "hhr", "pt cruiser", "xd", "tc", "sunfire", "vibe", "g5", "ion", "sl1", "sl2"]),
        ("WAGON", ["wagon", "outback", "v70", "v60", "allroad", "estate", "magnum", "flex"]),
    ]

    private static let tuner = ["civic", "integra", "rsx", "prelude", "s2000", "crx", "del sol", "supra",
                                "celica", "mr2", "86", "fr-s", "frs", "brz", "wrx", "sti", "impreza", "240sx",
                                "silvia", "skyline", "gt-r", "gtr", "300zx", "350z", "370z", "rx-7", "rx7",
                                "rx-8", "rx8", "miata", "mx-5", "eclipse", "lancer", "evolution", "3000gt", "tc",
                                "is300", "g35", "g37", "corolla", "sentra", "180sx", "chaser", "aristo", "starlet"]
    private static let tunerMakes: Set<String> = ["honda", "acura", "toyota", "nissan", "datsun", "mazda", "subaru",
                                                  "mitsubishi", "scion", "lexus", "infiniti"]
    private static let lowrider = ["impala", "caprice", "monte carlo", "el camino", "bel air", "belair", "chevelle",
                                   "malibu", "deville", "de ville", "fleetwood", "eldorado", "seville", "continental",
                                   "town car", "regal", "riviera", "cutlass", "grand prix", "thunderbird", "ltd",
                                   "grand marquis", "electra", "lesabre", "bonneville", "delta 88", "biscayne"]

    // MARK: Build

    static func vehicle(from g: CarRecognizer.Guess) -> VehicleID {
        let make = g.make
        let model = g.model
        let year = g.year
        let key = make.lowercased()
        let name = " " + (make + " " + model).lowercased() + " "
        let modelName = " " + model.lowercased() + " "
        // Seeded per model so a model always shares its fee and core stats.
        var seeded = SeededRNG(seed: fnv(make.lowercased() + "|" + model.lowercased()))

        func has(_ word: String, in text: String) -> Bool { text.contains(" " + word + " ") }

        // Tier and body.
        var tier = tierByMake[key] ?? 1
        var body = g.body.isEmpty ? "" : g.body
        for (kw, t, b) in special where has(kw, in: name) {
            tier = max(tier, t)
            if body.isEmpty || b == "SUPER" { body = b }
        }
        if body.isEmpty || body == "SEDAN" || body == "COUPE" {
            for (kind, list) in words where list.contains(where: { has($0, in: modelName) }) {
                // A body hint like COUPE from the dataset beats a vaguer keyword match.
                if body == "COUPE", kind == "COMPACT" || kind == "WAGON" { continue }
                body = kind
                break
            }
        }
        if body.isEmpty { body = "SEDAN" }
        if tier == 4, body != "SUV" { body = "SUPER" }
        if key == "can-am" || key == "polaris" { body = "SPORT" }

        // No year (Show year off): treat it as a typical age.
        let age = year > 1900 ? max(0, currentYear - year) : 8
        // The same car (make, model, year) always rolls the same condition, so its value is stable.
        var carSeed = SeededRNG(seed: fnv(make.lowercased() + "|" + model.lowercased() + "|" + String(year)))

        // Era.
        let decade = year > 1900 ? "\(year / 10 * 10)s" : ""
        let condition = rollCondition(age: age, rng: &carSeed)
        var stage: String
        switch age {
        case ..<10: stage = "CURRENT"
        case 10..<25: stage = "MODERN"
        default: stage = (condition == "TOP" || condition == "GOOD") ? "RESTORED" : "CLASSIC"
        }
        let era = decade.isEmpty ? stage : "\(decade) \(stage)"

        // Value: the model's new price (built-in table) aged by how that kind of car holds value.
        // Unknown models fall back to a price from brand class and body type.
        var value: Double
        if let p = CarPrices.lookup(make: make, model: model) {
            value = p.newPrice * CarPrices.retention(age: age, kind: p.kind)
        } else {
            let baseNews: [Double] = [17_000, 27_000, 45_000, 90_000, 260_000]
            let baseNew = baseNews[tier]
            let bodyMult: [String: Double] = ["SUV": 1.15, "TRUCK": 1.1, "VAN": 1.05, "SPORT": 1.3, "MUSCLE": 1.1,
                                              "SUPER": 1.6, "COMPACT": 0.8, "CONVERTIBLE": 1.1, "COUPE": 1.0]
            let kind = ["SPORT": "s", "MUSCLE": "s", "SUPER": "s", "TRUCK": "h"][body] ?? (tier >= 2 ? "l" : "n")
            value = baseNew * (bodyMult[body] ?? 1) * CarPrices.retention(age: age, kind: kind)
        }
        value = max(value, 900)

        // Cost to Register = what this one is worth (its condition moves it a little);
        // Sell Value keeps the game's share of that ($10,000 of $87,400).
        let condMults: [String: Double] = ["SCRAP": 0.5, "POOR": 0.8, "AVERAGE": 1.0, "GOOD": 1.08, "TOP": 1.18]
        let register = Int((value * (condMults[condition] ?? 1.0) / 50).rounded()) * 50
        let sell = max(100, round5(Double(register) * 0.1144))

        // Stats (0-100).
        let speedBase: [String: Double] = ["SEDAN": 50, "COMPACT": 42, "SUV": 45, "TRUCK": 44, "VAN": 36,
                                           "WAGON": 46, "COUPE": 56, "CONVERTIBLE": 56, "SPORT": 76,
                                           "MUSCLE": 72, "SUPER": 92]
        let tierBonuses: [Double] = [-6, 0, 6, 10, 16]
        let tierBonus = tierBonuses[tier]
        let yearBonus = min(8, max(-12, Double(year > 1900 ? year - 1995 : 0) * 0.3))
        func jitter() -> Double { Double.random(in: -5...5, using: &seeded) }
        let speed = (speedBase[body] ?? 50) + tierBonus + yearBonus + jitter()
        let accel = speed + (body == "TRUCK" || body == "VAN" ? -6 : 2) + jitter()
        let asphalt: Double = { () -> Double in
            switch body {
            case "SUPER": return 90
            case "SPORT": return 78
            case "COUPE", "CONVERTIBLE": return 60
            case "MUSCLE": return 52
            case "TRUCK", "VAN": return 32
            case "SUV": return 40
            default: return 50
            }
        }() + tierBonus + yearBonus * 0.5 + jitter()
        let offroad: Double = { () -> Double in
            switch body {
            case "SUV": return 72
            case "TRUCK": return 70
            case "VAN": return 30
            case "SUPER", "SPORT": return 12
            case "MUSCLE", "COUPE", "CONVERTIBLE": return 22
            default: return 30
            }
        }() + jitter()
        let strength: Double = { () -> Double in
            switch body {
            case "TRUCK": return 82
            case "SUV": return 74
            case "VAN": return 70
            case "COMPACT": return 34
            case "SUPER", "SPORT": return 40
            case "MUSCLE": return 58
            default: return 52
            }
        }() + (age > 35 ? 8 : 0) + jitter()

        // Seats and storage.
        let seatTable: [String: Int] = ["SEDAN": 5, "COMPACT": 4, "COUPE": 4, "CONVERTIBLE": 2, "SPORT": 2, "SUPER": 2,
                          "MUSCLE": 4, "SUV": tier >= 2 ? 7 : 5, "TRUCK": 3, "VAN": 7, "WAGON": 5]
        let seats = seatTable[body] ?? 4
        let storageTable: [String: String] = ["COMPACT": "SMALL", "SEDAN": "MEDIUM", "COUPE": "SMALL", "CONVERTIBLE": "SMALL",
                               "SPORT": "SMALL", "SUPER": "NONE", "MUSCLE": "MEDIUM", "SUV": "LARGE",
                               "TRUCK": "HUGE", "VAN": "HUGE", "WAGON": "LARGE"]
        let storage = storageTable[body] ?? "MEDIUM"

        // Specialist.
        var specialist = "NONE"
        if tunerMakes.contains(key), tuner.contains(where: { has($0, in: modelName) }), year >= 1980 {
            specialist = "TUNER"
        } else if lowrider.contains(where: { has($0, in: modelName) }), year > 1900, year < 1997 {
            specialist = "LOWRIDERS"
        }

        let keylessYears: [Int] = [2016, 2013, 2006, 2005, 2004]
        let keylessFrom = keylessYears[tier]
        let tierNames: [String] = ["ECONOMY", "STANDARD", "PREMIUM", "LUXURY", "EXOTIC"]
        let tierName = tierNames[tier]

        return VehicleID(
            vehicleFound: true,
            make: make,
            model: model,
            year: year,
            logoSlug: make.lowercased().replacingOccurrences(of: " ", with: "-"),
            bodyType: body,
            era: era,
            seats: seats,
            storage: storage,
            bodyCondition: condition,
            keyless: year >= keylessFrom,
            luxuryTier: tierName,
            sellValueUsd: max(75, sell),
            costToRegisterUsd: register,
            speed: clamp(speed),
            acceleration: clamp(accel),
            asphaltHandling: clamp(asphalt),
            offroadHandling: clamp(offroad),
            strength: clamp(strength),
            specialist: specialist,
            confidence: g.confidence
        )
    }

    private static func rollCondition<R: RandomNumberGenerator>(age: Int, rng: inout R) -> String {
        let table: [(String, Double)]
        switch age {
        case ..<5: table = [("TOP", 40), ("GOOD", 45), ("AVERAGE", 15)]
        case 5..<15: table = [("TOP", 5), ("GOOD", 35), ("AVERAGE", 45), ("POOR", 15)]
        case 15..<30: table = [("GOOD", 15), ("AVERAGE", 40), ("POOR", 35), ("SCRAP", 10)]
        default: table = [("TOP", 10), ("GOOD", 15), ("AVERAGE", 30), ("POOR", 30), ("SCRAP", 15)]
        }
        var r = Double.random(in: 0..<table.reduce(0) { $0 + $1.1 }, using: &rng)
        for (name, w) in table {
            if r < w { return name }
            r -= w
        }
        return "AVERAGE"
    }

    private static func clamp(_ v: Double) -> Int { Int(min(100, max(1, v.rounded()))) }
    private static func round5(_ v: Double) -> Int { Int((v / 5).rounded()) * 5 }

    static func fnv(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return h
    }
}

/// New prices from car_prices.json, and how each kind of car loses (or gains) value with age.
enum CarPrices {
    struct Price {
        let newPrice: Double // today's dollars
        let kind: String     // h holds, n normal, l luxury, e electric, s enthusiast, c collectible
    }

    /// make -> model key -> price. Keys are lowercase letters and digits only.
    private static let table: [String: [String: Price]] = {
        guard let url = Bundle.main.url(forResource: "car_prices", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        var out: [String: [String: Price]] = [:]
        for (make, value) in json {
            guard let models = value as? [String: Any] else { continue }
            var m: [String: Price] = [:]
            for (key, entry) in models {
                guard let pair = entry as? [Any], pair.count == 2,
                      let k = (pair[0] as? NSNumber)?.doubleValue, let kind = pair[1] as? String else { continue }
                m[key] = Price(newPrice: k * 1000, kind: kind)
            }
            out[make] = m
        }
        return out
    }()

    private static let makeAliases: [String: String] = [
        "mercedes": "mercedes-benz", "mercedes benz": "mercedes-benz", "chevy": "chevrolet",
        "vw": "volkswagen", "landrover": "land rover", "land-rover": "land rover", "rolls royce": "rolls-royce",
        "alfa": "alfa romeo", "alfa-romeo": "alfa romeo", "aston": "aston martin", "aston-martin": "aston martin",
        "mercedes-amg": "mercedes-benz", "amg": "mercedes-benz", "range rover": "land rover",
    ]

    private static func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// Finds the model's price: an exact name, else the longest listed name the model starts with
    /// ("silverado1500crewcab" -> "silverado1500"), else the shortest listed name starting with it,
    /// else the make's typical price.
    static func lookup(make: String, model: String) -> Price? {
        let mk = make.lowercased().trimmingCharacters(in: .whitespaces)
        guard let models = table[mk] ?? table[makeAliases[mk] ?? ""] else { return nil }
        var q = key(model)
        let brand = makeAliases[mk] ?? mk
        // "330i" / "M340i" -> 3 Series; "C300" / "GLE 350" -> C-Class / GLE.
        if brand == "bmw", models[q] == nil {
            let digits = q.drop { $0 == "m" }.prefix { $0.isNumber }
            // "330i" (starts with a number) or "m340i" (M plus three digits): the series is the first digit.
            if let d = digits.first, q.first?.isNumber == true || (q.hasPrefix("m") && digits.count == 3) {
                q = "\(d)series"
            }
        }
        if brand == "mercedes-benz", models[q] == nil {
            let letters = String(q.prefix { $0.isLetter })
            if !letters.isEmpty, letters.count < q.count, models[letters] == nil, models[letters + "class"] != nil {
                q = letters + "class"
            }
        }
        if let p = models[q] { return p }
        if let k = models.keys.filter({ $0 != "_" && q.hasPrefix($0) }).max(by: { $0.count < $1.count }) { return models[k] }
        if !q.isEmpty, let k = models.keys.filter({ $0 != "_" && $0.hasPrefix(q) }).min(by: { $0.count < $1.count }) { return models[k] }
        return models["_"]
    }

    /// Share of the new price a car of this kind is worth at `age` years.
    static func retention(age: Int, kind: String) -> Double {
        let a = Double(age)
        func curve(_ first: Double, _ yearly: Double) -> Double { a < 1 ? (1 + first) / 2 : first * pow(yearly, a - 1) }
        switch kind {
        case "h": return max(0.12, curve(0.88, 0.93))
        case "l": return max(0.05, curve(0.80, 0.87))
        case "e": return max(0.06, curve(0.78, 0.88))
        case "s": return max(curve(0.88, 0.94), a >= 20 ? 0.25 : 0.2) // enthusiast cars level off
        case "c":
            let dep = curve(0.92, 0.95)
            if a >= 18 { return max(dep, min(1.6, 0.45 + 0.03 * (a - 18))) } // collectibles climb again
            return max(dep, 0.4)
        default: return max(0.06, curve(0.84, 0.90))
        }
    }
}

/// A tiny deterministic random generator (SplitMix64), so a model's fee and stats stay the same.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
