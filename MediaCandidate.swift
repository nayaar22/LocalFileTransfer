import Foundation
import WebKit

enum MediaKind: String {
    case hls, dash, file, blob, mse

    var label: String {
        switch self {
        case .hls: return "Flux HLS"
        case .dash: return "Flux DASH"
        case .file: return "Fichier"
        case .blob: return "Vidéo de la page"
        case .mse: return "Lecteur de la page"
        }
    }
}

/// Un média repéré dans la page affichée.
struct MediaCandidate: Identifiable {
    let id: String
    let kind: MediaKind
    let url: String
    var title: String
    var page: String
    var size: Int?
    var ref: String?
    var drm: Bool
    var live: Bool
    var capture: Bool
    var frame: WKFrameInfo?
    var tab: UUID?

    var host: String { URL(string: url)?.host ?? "" }

    var displayName: String {
        if let u = URL(string: url), !u.lastPathComponent.isEmpty, u.scheme?.hasPrefix("http") == true {
            let n = u.lastPathComponent
            if n.count > 3 { return n }
        }
        return title.isEmpty ? kind.label : title
    }
}

/// Noms aléatoires à chaque lancement + réglages envoyés au script de détection.
enum MediaConfig {
    static let handlerName = "md_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    static let apiName = "__ma_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")

    struct Payload: Codable {
        var handler: String
        var api: String
        var mse: Bool
    }

    static var snifferEnabled: Bool {
        UserDefaults.standard.object(forKey: "dlSniffer") as? Bool ?? true
    }
    static var mseEnabled: Bool {
        UserDefaults.standard.bool(forKey: "dlMSE")
    }

    static func payload() -> Payload {
        Payload(handler: handlerName, api: apiName, mse: mseEnabled)
    }

    static var key: String {
        "\(snifferEnabled)|\(mseEnabled)|\(handlerName)|\(apiName)"
    }
}
