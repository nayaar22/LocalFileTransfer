import Foundation
import WebKit

/// Script utilisateur (équivalent des extensions sur iOS) : compatible avec le format « userscript » courant
/// (// ==UserScript== @match @exclude @run-at @noframes) et une partie de l'API GM_*.
struct UserScript: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var code: String
    var enabled = true
    var sourceURL: String?
    var matches: [String] = []
    var excludes: [String] = []
    var runAt: String = "document-end"
    var frames: Bool = false
    var version: String = ""
}

struct UserScriptMeta {
    var name: String?
    var matches: [String] = []
    var excludes: [String] = []
    var runAt = "document-end"
    var noframes = false
    var version = ""
}

enum UserScriptParser {
    static func parse(_ code: String) -> UserScriptMeta {
        var meta = UserScriptMeta()
        var inside = false
        for raw in code.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("// ==UserScript==") || line.hasPrefix("//==UserScript==") { inside = true; continue }
            if line.hasPrefix("// ==/UserScript==") || line.hasPrefix("//==/UserScript==") { break }
            guard inside, line.hasPrefix("//") else { continue }
            var rest = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard rest.hasPrefix("@") else { continue }
            rest.removeFirst()
            let parts = rest.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard let keyPart = parts.first else { continue }
            let key = String(keyPart).lowercased()
            let value = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            switch key {
            case "name": if meta.name == nil { meta.name = value }
            case "match", "include": if !value.isEmpty { meta.matches.append(value) }
            case "exclude", "exclude-match": if !value.isEmpty { meta.excludes.append(value) }
            case "run-at": meta.runAt = value.replacingOccurrences(of: "_", with: "-")
            case "noframes": meta.noframes = true
            case "version": meta.version = value
            default: break
            }
        }
        return meta
    }
}

final class UserScriptStore: ObservableObject {
    static let shared = UserScriptStore()

    @Published var scripts: [UserScript] = []
    var onChange: (() -> Void)?

    init() {
        scripts = JSONFile.load("userscripts.json", as: [UserScript].self) ?? []
    }

    func save() {
        JSONFile.save(scripts, name: "userscripts.json")
        onChange?()
    }

    /// Ajoute ou met à jour un script à partir de son code source.
    @discardableResult
    func upsert(id: UUID? = nil, code: String, fallbackName: String = "Script", sourceURL: String? = nil) -> UserScript {
        let meta = UserScriptParser.parse(code)
        var s = UserScript(name: meta.name ?? fallbackName, code: code)
        s.matches = meta.matches
        s.excludes = meta.excludes
        s.runAt = meta.runAt
        s.frames = !meta.noframes
        s.version = meta.version
        s.sourceURL = sourceURL
        if let id = id, let i = scripts.firstIndex(where: { $0.id == id }) {
            s.id = id
            s.enabled = scripts[i].enabled
            if sourceURL == nil { s.sourceURL = scripts[i].sourceURL }
            scripts[i] = s
        } else {
            scripts.append(s)
        }
        save()
        return s
    }

    func toggle(_ s: UserScript) {
        if let i = scripts.firstIndex(where: { $0.id == s.id }) { scripts[i].enabled.toggle() }
        save()
    }

    func remove(at offsets: IndexSet) {
        scripts.remove(atOffsets: offsets)
        save()
    }

    func importFrom(url: String) async -> String {
        guard let u = URL(string: url), u.scheme == "https" || u.scheme == "http" else { return "Adresse invalide." }
        do {
            let (data, resp) = try await URLSession.shared.data(from: u)
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { return "Le serveur a répondu \(h.statusCode)." }
            let code = String(decoding: data, as: UTF8.self)
            guard code.contains("==UserScript==") || code.count > 20 else { return "Ce n'est pas un script." }
            let fallback = u.lastPathComponent.replacingOccurrences(of: ".user.js", with: "")
            await MainActor.run { _ = self.upsert(code: code, fallbackName: fallback, sourceURL: url) }
            return "Script ajouté."
        } catch {
            return "Échec : \(error.localizedDescription)"
        }
    }

    /// Code complet injecté dans les pages pour un script (filtrage d'adresse + API GM_*).
    static func wrapped(_ s: UserScript) -> String {
        let meta: [String: Any] = [
            "id": s.id.uuidString, "name": s.name, "version": s.version,
            "matches": s.matches, "excludes": s.excludes, "runAt": s.runAt, "frames": s.frames
        ]
        let json = (try? JSONSerialization.data(withJSONObject: meta)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return PageScripts.userScriptWrapper
            .replacingOccurrences(of: "__META__", with: json)
            .replacingOccurrences(of: "__CODE__", with: s.code)
    }

    func injectedScripts() -> [WKUserScript] {
        scripts.filter { $0.enabled }.map { s in
            WKUserScript(source: UserScriptStore.wrapped(s),
                         injectionTime: s.runAt == "document-start" ? .atDocumentStart : .atDocumentEnd,
                         forMainFrameOnly: !s.frames,
                         in: .page)
        }
    }

    // MARK: - Bibliothèque

    static let blankTemplate = """
    // ==UserScript==
    // @name         Mon script
    // @match        *://*.example.com/*
    // @run-at       document-end
    // ==/UserScript==

    // Ton code ici. Exemple : cacher un élément.
    GM_addStyle('.annonce { display: none !important; }');
    """

    struct Template: Identifiable {
        var id: String { name }
        var name: String
        var detail: String
        var code: String
    }

    static let library: [Template] = [
        Template(name: "Vitesse vidéo", detail: "Bouton flottant pour accélérer ou ralentir les vidéos (0,5× à 3×).", code: """
        // ==UserScript==
        // @name Vitesse vidéo
        // @match *://*/*
        // @run-at document-end
        // ==/UserScript==
        var speeds = [1, 1.25, 1.5, 2, 3, 0.5];
        var idx = 0;
        var btn = document.createElement('div');
        btn.style.cssText = 'position:fixed;left:8px;bottom:120px;z-index:2147483646;background:rgba(0,0,0,.65);color:#fff;font:600 13px -apple-system,sans-serif;padding:7px 11px;border-radius:14px;display:none';
        btn.textContent = '1×';
        btn.addEventListener('click', function () {
          idx = (idx + 1) % speeds.length;
          document.querySelectorAll('video').forEach(function (v) { v.playbackRate = speeds[idx]; });
          btn.textContent = speeds[idx] + '×';
        });
        document.documentElement.appendChild(btn);
        setInterval(function () {
          var has = document.querySelector('video');
          btn.style.display = has ? 'block' : 'none';
          if (has && speeds[idx] !== 1) { document.querySelectorAll('video').forEach(function (v) { if (v.playbackRate !== speeds[idx]) { v.playbackRate = speeds[idx]; } }); }
        }, 1500);
        """),
        Template(name: "Liens propres", detail: "Retire utm_, fbclid, gclid… de l'adresse affichée et partagée.", code: """
        // ==UserScript==
        // @name Liens propres
        // @match *://*/*
        // @run-at document-start
        // @noframes
        // ==/UserScript==
        try {
          var u = new URL(location.href), changed = false;
          Array.from(u.searchParams.keys()).forEach(function (k) {
            if (/^(utm_|fbclid|gclid|dclid|msclkid|mc_eid|igshid|yclid|_hsenc|_hsmi|ref_src)/i.test(k)) { u.searchParams.delete(k); changed = true; }
          });
          if (changed) { history.replaceState(null, '', u.toString()); }
        } catch (e) {}
        """),
        Template(name: "Zoom toujours autorisé", detail: "Force le pincement pour zoomer, même sur les sites qui l'interdisent.", code: """
        // ==UserScript==
        // @name Zoom toujours autorisé
        // @match *://*/*
        // @run-at document-end
        // @noframes
        // ==/UserScript==
        var m = document.querySelector('meta[name=viewport]');
        if (m) { m.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=10, user-scalable=yes'); }
        """),
        Template(name: "Pas de lecture auto", detail: "Empêche les vidéos de démarrer toutes seules.", code: """
        // ==UserScript==
        // @name Pas de lecture auto
        // @match *://*/*
        // @run-at document-end
        // ==/UserScript==
        function stop() {
          document.querySelectorAll('video[autoplay]').forEach(function (v) { v.removeAttribute('autoplay'); v.autoplay = false; if (!v.__novaTouched) { v.__novaTouched = true; v.pause(); } });
        }
        stop();
        new MutationObserver(stop).observe(document.documentElement, { childList: true, subtree: true });
        """),
        Template(name: "Lecteur de texte plus lisible", detail: "Police plus grande et interligne aéré sur tous les sites.", code: """
        // ==UserScript==
        // @name Texte plus lisible
        // @match *://*/*
        // @run-at document-end
        // @noframes
        // ==/UserScript==
        GM_addStyle('body{line-height:1.6 !important} p,li{font-size:1.05em !important}');
        """)
    ]
}
