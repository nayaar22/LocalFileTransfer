import Foundation

struct GeoPlace: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let lat: Double
    let lon: Double
    let tz: String
    let lang: String
}

/// Changeur de localisation : le navigateur annonce aux sites une position, un fuseau horaire et une langue
/// d'un autre endroit. L'adresse IP, elle, ne change pas (il faudrait un VPN pour cela).
enum Geo {
    static let places: [GeoPlace] = [
        GeoPlace(name: "Paris", lat: 48.8566, lon: 2.3522, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Lyon", lat: 45.7640, lon: 4.8357, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Marseille", lat: 43.2965, lon: 5.3698, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Toulouse", lat: 43.6047, lon: 1.4442, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Nice", lat: 43.7102, lon: 7.2620, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Nantes", lat: 47.2184, lon: -1.5536, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Bordeaux", lat: 44.8378, lon: -0.5792, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Lille", lat: 50.6292, lon: 3.0573, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Strasbourg", lat: 48.5734, lon: 7.7521, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Rennes", lat: 48.1173, lon: -1.6778, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Montpellier", lat: 43.6108, lon: 3.8767, tz: "Europe/Paris", lang: "fr-FR"),
        GeoPlace(name: "Bruxelles", lat: 50.8503, lon: 4.3517, tz: "Europe/Brussels", lang: "fr-BE"),
        GeoPlace(name: "Genève", lat: 46.2044, lon: 6.1432, tz: "Europe/Zurich", lang: "fr-CH"),
        GeoPlace(name: "Montréal", lat: 45.5019, lon: -73.5674, tz: "America/Toronto", lang: "fr-CA")
    ]

    static let customName = "Autre"

    static var enabled: Bool { Prefs.bool("bLocOn", false) }
    static var placeName: String { UserDefaults.standard.string(forKey: "bLocPlace") ?? "Paris" }
    static var spoofTZ: Bool { Prefs.bool("bLocTZ", true) }
    static var spoofLang: Bool { Prefs.bool("bLocLang", true) }

    /// Lieu choisi (ou position personnalisée).
    static func current() -> GeoPlace {
        let d = UserDefaults.standard
        if placeName == customName {
            let lat = d.object(forKey: "bLocLat") as? Double ?? 48.8566
            let lon = d.object(forKey: "bLocLon") as? Double ?? 2.3522
            let tz = d.string(forKey: "bLocCustomTZ") ?? "Europe/Paris"
            let lang = d.string(forKey: "bLocCustomLang") ?? "fr-FR"
            return GeoPlace(name: customName, lat: min(90, max(-90, lat)), lon: min(180, max(-180, lon)), tz: tz, lang: lang)
        }
        return places.first(where: { $0.name == placeName }) ?? places[0]
    }

    /// Empreinte de la configuration, pour savoir quand recharger les scripts.
    static var key: String {
        guard enabled else { return "L0" }
        let p = current()
        return "L1\(p.name)\(p.lat)\(p.lon)\(p.tz)\(p.lang)\(spoofTZ)\(spoofLang)"
    }

    /// Script à injecter dans les pages, ou nil si le changeur est coupé.
    static func script() -> String? {
        guard enabled else { return nil }
        let p = current()
        let lang = p.lang.trimmingCharacters(in: .whitespaces)
        let base = lang.split(separator: "-").first.map(String.init) ?? lang
        var cfg: [String: Any] = ["lat": p.lat, "lon": p.lon]
        cfg["tz"] = spoofTZ ? p.tz : ""
        cfg["lang"] = spoofLang ? lang : ""
        cfg["langs"] = spoofLang ? [lang, base, "en-US", "en"] : []
        guard let data = try? JSONSerialization.data(withJSONObject: cfg),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return PageScripts.location.replacingOccurrences(of: "__CFG__", with: json)
    }
}
