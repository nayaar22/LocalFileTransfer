import Foundation
import WebKit

struct FilterList: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var url: String
    var enabled = true
    var updated: Date?
    var ruleCount = 0
}

/// Bloqueur de pubs et de pisteurs : règles natives WebKit (très rapides, aucune donnée ne quitte l'iPhone).
final class AdBlocker: ObservableObject {
    static let shared = AdBlocker()

    @Published var status = ""
    @Published var busy = false
    @Published var lists: [FilterList] = []

    /// Appelé quand une nouvelle liste de règles est prête.
    var onChange: (() -> Void)?
    private(set) var ruleList: WKContentRuleList?
    private var rebuildTask: Task<Void, Never>?

    static let presets: [(name: String, url: String)] = [
        ("EasyList (pubs)", "https://easylist.to/easylist/easylist.txt"),
        ("EasyPrivacy (pisteurs)", "https://easylist.to/easylist/easyprivacy.txt"),
        ("Liste FR", "https://easylist-downloads.adblockplus.org/liste_fr.txt"),
        ("Serveurs de pubs (Peter Lowe)", "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0")
    ]

    init() {
        lists = JSONFile.load("filterlists.json", as: [FilterList].self) ?? []
        // Récupère tout de suite les règles déjà compilées au lancement précédent.
        WKContentRuleListStore.default().lookUpContentRuleList(forIdentifier: "nova-shield") { [weak self] list, _ in
            DispatchQueue.main.async {
                guard let self = self, self.ruleList == nil, let l = list else { return }
                self.ruleList = l
                self.onChange?()
            }
        }
    }

    // MARK: - Listes de base

    static let adDomains: [String] = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "googletagservices.com", "2mdn.net",
        "adnxs.com", "adsrvr.org", "adform.net", "advertising.com", "adcolony.com", "applovin.com",
        "amazon-adsystem.com", "bidswitch.net", "casalemedia.com", "contextweb.com", "criteo.com", "criteo.net",
        "openx.net", "pubmatic.com", "rubiconproject.com", "smartadserver.com", "sharethrough.com", "taboola.com",
        "outbrain.com", "teads.tv", "yieldmo.com", "triplelift.com", "moatads.com", "33across.com", "indexww.com",
        "lijit.com", "sovrn.com", "media.net", "mgid.com", "revcontent.com", "zedo.com", "adroll.com",
        "undertone.com", "spotxchange.com", "springserve.com", "stickyadstv.com", "tapad.com", "adtechus.com",
        "serving-sys.com", "popads.net", "popcash.net", "propellerads.com", "exoclick.com", "juicyads.com",
        "trafficjunky.net", "adsterra.com", "hilltopads.net", "clickadu.com", "adcash.com", "richads.com",
        "onclickads.net", "ad-maven.com", "admaven.com", "monetag.com", "tsyndicate.com", "a-ads.com",
        "bidvertiser.com", "infolinks.com", "adskeeper.com", "adspyglass.com", "trafficstars.com", "realsrv.com",
        "adtng.com", "weborama.com", "ligatus.com", "nexx360.io", "adagio.io", "improvedigital.com",
        "adotmob.com", "seedtag.com", "ogury.com", "ads.yahoo.com", "adition.com", "adition.net",
        "gumgum.com", "unrulymedia.com", "connatix.com", "primis.tech", "vidazoo.com", "ay.delivery",
        "adnuntius.com", "adthrive.com", "mediavine.com", "ezoic.net", "ezodn.com", "kargo.com", "inmobi.com",
        "mopub.com", "unityads.unity3d.com", "ads.tiktok.com", "ads.pinterest.com", "ads.linkedin.com",
        "advertising.amazon.com", "yandexadexchange.net", "adriver.ru", "mc.yandex.ru", "adsafeprotected.com",
        "doubleverify.com", "flashtalking.com", "pippio.com", "bttrack.com", "rfihub.com", "mathtag.com",
        "lkqd.net", "bluekai.com", "adhigh.net", "adx.ws", "yldbt.com", "onetag-sys.com", "richaudience.com",
        "emxdgt.com", "cpmstar.com", "adsymptotic.com", "adblade.com", "content-ad.net", "zemanta.com",
        "plista.com", "yieldlab.net", "smaato.net", "tremorhub.com", "videohub.tv", "freewheel.tv"
    ]

    static let trackerDomains: [String] = [
        "google-analytics.com", "googletagmanager.com", "hotjar.com", "hotjar.io", "mouseflow.com", "fullstory.com",
        "crazyegg.com", "luckyorange.com", "clarity.ms", "segment.io", "segment.com", "mixpanel.com", "amplitude.com",
        "heapanalytics.com", "scorecardresearch.com", "quantserve.com", "quantcount.com", "chartbeat.com", "chartbeat.net",
        "comscore.com", "imrworldwide.com", "adjust.com", "appsflyer.com", "kochava.com", "singular.net",
        "bat.bing.com", "px.ads.linkedin.com", "analytics.twitter.com", "ads-twitter.com", "analytics.tiktok.com",
        "sc-static.net", "tr.snapchat.com", "ct.pinterest.com", "analytics.pinterest.com", "krxd.net", "demdex.net",
        "omtrdc.net", "2o7.net", "everesttech.net", "exelator.com", "agkn.com", "rlcdn.com", "liveramp.com",
        "id5-sync.com", "crwdcntrl.net", "addthis.com", "sharethis.com", "mookie1.com", "bounceexchange.com",
        "permutive.com", "tiqcdn.com", "tealiumiq.com", "statcounter.com", "histats.com", "ioam.de", "xiti.com",
        "atinternet-solutions.com", "eulerian.net", "tradedoubler.com", "branch.io", "newrelic.com", "nr-data.net", "pingdom.net", "parsely.com",
        "marketo.net", "pardot.com", "hs-analytics.net", "hsadspixel.net", "adobedtm.com", "ensighten.com",
        "yandex.ru/metrika", "stats.wp.com", "pixel.wp.com", "connect.facebook.net/signals", "facebook.com/tr"
    ]

    static let cosmeticSelectors: [String] = [
        "ins.adsbygoogle", ".adsbygoogle", "[id^=\"google_ads\"]", "[id^=\"div-gpt-ad\"]", "[id^=\"ad-slot\"]",
        "[class*=\"ad-banner\"]", "[class*=\"adbanner\"]", "[class*=\"advert-\"]", "[class*=\"-advert\"]",
        "[id*=\"sponsored\"]", "[class*=\"sponsored-\"]", ".ad-container", ".ad-wrapper", ".ad-slot", ".ads-container",
        ".banner-ad", ".top-ad", ".sidebar-ad", ".sticky-ad", "[aria-label=\"Advertisement\"]", "[aria-label=\"Publicité\"]",
        "[data-ad-slot]", "[data-ad-unit]", "[data-testid=\"ad\"]", "iframe[src*=\"doubleclick\"]", "iframe[src*=\"googlesyndication\"]",
        "a[href*=\"doubleclick.net\"]", "a[href*=\"googleadservices\"]", "#taboola-below-article", ".OUTBRAIN", ".taboola",
        "[id*=\"taboola\"]", "[id*=\"outbrain\"]"
    ]

    static let cookieSelectors: [String] = [
        "#onetrust-banner-sdk", "#onetrust-consent-sdk", ".onetrust-pc-dark-filter", "#CybotCookiebotDialog",
        "#CybotCookiebotDialogBodyUnderlay", "#didomi-host", "#didomi-popup", ".didomi-popup-backdrop",
        "#truste-consent-track", ".truste_overlay", "#cookie-law-info-bar", "#cookiescript_injected",
        ".cc-window", ".cc-banner", "#cookie-banner", ".cookie-banner", "#cookie-notice", ".cookie-notice",
        "#cookieconsent", ".cookieconsent", "#gdpr-cookie-notice", ".gdpr-banner", "#consent-banner",
        ".qc-cmp2-container", "#qc-cmp2-container", "[id^=\"sp_message_container\"]", ".sp_veil", "#usercentrics-root",
        "#axeptio_overlay", "#axeptio_btn", ".fc-consent-root", "#tarteaucitronRoot", "#tarteaucitronAlertBig",
        "#cmp-container", ".cmp-container", "#consent_blackbar", "[class*=\"cookie-consent\"]", "[id*=\"cookie-consent\"]"
    ]

    // MARK: - Convertisseur de listes (format Adblock Plus / EasyList)

    struct Parsed {
        var domains: [String] = []
        var thirdPartyDomains: [String] = []
        var selectors: [String] = []
    }

    static func parseABP(_ text: String, limit: Int = 35000) -> Parsed {
        var p = Parsed()
        var seen = Set<String>()
        var seenSel = Set<String>()
        let bad = ["{", "}", "\\", ":-abp-", ":has-text", ":matches-css", ":xpath", ":style", "+js", ":upward", ":remove", ":nth-ancestor", ":min-text"]
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            if p.domains.count + p.thirdPartyDomains.count >= limit { break }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") || line.hasPrefix("@@") { continue }

            if let r = line.range(of: "##") {
                let left = line[line.startIndex..<r.lowerBound]
                let sel = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if left.isEmpty && !sel.isEmpty && sel.count < 160 && !bad.contains(where: { sel.contains($0) }) && !seenSel.contains(sel) {
                    seenSel.insert(sel)
                    p.selectors.append(sel)
                }
                continue
            }
            if line.contains("#@#") || line.contains("#?#") || line.contains("#$#") || line.contains("#%#") { continue }

            if line.hasPrefix("||") {
                var body = String(line.dropFirst(2))
                var options: [String] = []
                if let d = body.firstIndex(of: "$") {
                    options = body[body.index(after: d)...].split(separator: ",").map { String($0) }
                    body = String(body[body.startIndex..<d])
                }
                guard body.hasSuffix("^") else { continue }
                body.removeLast()
                let domain = body.lowercased()
                guard isDomain(domain) else { continue }
                var third = false
                var ok = true
                for o in options {
                    if o == "third-party" || o == "3p" { third = true }
                    else if o == "important" { continue }
                    else { ok = false }
                }
                guard ok else { continue }
                let key = (third ? "t:" : "a:") + domain
                if seen.contains(key) { continue }
                seen.insert(key)
                if third { p.thirdPartyDomains.append(domain) } else { p.domains.append(domain) }
            }
        }
        return p
    }

    static func isDomain(_ s: String) -> Bool {
        guard s.count >= 4, s.count < 100, s.contains("."), !s.hasPrefix("."), !s.hasSuffix(".") else { return false }
        return s.unicodeScalars.allSatisfy { ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57) || $0 == "." || $0 == "-" }
    }

    // MARK: - Fabrication des règles WebKit

    static func domainRule(_ d: String, thirdParty: Bool) -> [String: Any] {
        let esc = d.replacingOccurrences(of: ".", with: "\\.")
        var trigger: [String: Any] = ["url-filter": "^https?://([^/]+\\.)?" + esc + "[:/]"]
        if thirdParty { trigger["load-type"] = ["third-party"] }
        return ["trigger": trigger, "action": ["type": "block"]]
    }

    static func pathRule(_ pattern: String) -> [String: Any] {
        return ["trigger": ["url-filter": pattern, "load-type": ["third-party"]], "action": ["type": "block"]]
    }

    static func hideRules(_ selectors: [String]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var i = 0
        while i < selectors.count {
            let chunk = Array(selectors[i..<min(i + 60, selectors.count)])
            out.append(["trigger": ["url-filter": ".*"], "action": ["type": "css-display-none", "selector": chunk.joined(separator: ", ")]])
            i += 60
        }
        return out
    }

    func buildRules(extra: Parsed) -> [[String: Any]] {
        var rules: [[String: Any]] = []
        if Prefs.adblock {
            for d in Self.adDomains { rules.append(Self.domainRule(d, thirdParty: false)) }
            for d in extra.domains { rules.append(Self.domainRule(d, thirdParty: false)) }
            for d in extra.thirdPartyDomains { rules.append(Self.domainRule(d, thirdParty: true)) }
        }
        if Prefs.trackers {
            for d in Self.trackerDomains {
                if d.contains("/") {
                    let esc = d.replacingOccurrences(of: ".", with: "\\.")
                    rules.append(Self.pathRule("^https?://([^/]+\\.)?" + esc))
                } else {
                    rules.append(Self.domainRule(d, thirdParty: true))
                }
            }
        }
        var sel: [String] = []
        if Prefs.adblock && Prefs.cosmetic { sel += Self.cosmeticSelectors + extra.selectors.prefix(3000) }
        if Prefs.cookieBanners { sel += Self.cookieSelectors }
        rules += Self.hideRules(sel)
        // Sites où le bouclier est coupé : doit rester à la fin.
        let off = Prefs.shieldOff
        if !off.isEmpty {
            rules.append(["trigger": ["url-filter": ".*", "if-domain": off.map { "*" + $0 }], "action": ["type": "ignore-previous-rules"]])
        }
        return rules
    }

    // MARK: - Compilation

    func rebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { await self.performRebuild() }
    }

    @MainActor
    private func setStatus(_ s: String, busy: Bool) {
        status = s
        self.busy = busy
    }

    private func performRebuild() async {
        await setStatus("Compilation des règles…", busy: true)
        let enabled = lists.filter { $0.enabled }
        let extra: Parsed = await Task.detached(priority: .utility) { () -> Parsed in
            var all = Parsed()
            for l in enabled {
                guard let text = try? String(contentsOf: AdBlocker.fileURL(l.id), encoding: .utf8) else { continue }
                let p = AdBlocker.parseABP(text)
                all.domains += p.domains
                all.thirdPartyDomains += p.thirdPartyDomains
                all.selectors += p.selectors
            }
            return all
        }.value
        if Task.isCancelled { return }

        var compiled: WKContentRuleList?
        var message = ""
        for attempt in 0..<2 {
            let rules = buildRules(extra: attempt == 0 ? extra : Parsed())
            guard !rules.isEmpty else { message = "Bouclier désactivé"; break }
            guard let data = try? JSONSerialization.data(withJSONObject: rules),
                  let json = String(data: data, encoding: .utf8) else { continue }
            do {
                let l: WKContentRuleList? = try await WKContentRuleListStore.default()
                    .compileContentRuleList(forIdentifier: "nova-shield", encodedContentRuleList: json)
                compiled = l
                message = "\(rules.count) règles actives" + (attempt == 1 ? " (listes importées ignorées : erreur)" : "")
                break
            } catch {
                message = "Erreur de compilation : \(error.localizedDescription)"
            }
        }
        if Task.isCancelled { return }
        let result = compiled
        let msg = message
        await MainActor.run {
            self.ruleList = result
            self.status = msg
            self.busy = false
            self.onChange?()
        }
    }

    // MARK: - Listes importées

    static func fileURL(_ id: UUID) -> URL {
        let d = JSONFile.dir.appendingPathComponent("lists", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(id.uuidString + ".txt")
    }

    private func saveLists() { JSONFile.save(lists, name: "filterlists.json") }

    @MainActor
    func addList(name: String, url: String) async {
        guard let u = URL(string: url), u.scheme == "https" || u.scheme == "http" else {
            status = "Adresse invalide."
            return
        }
        status = "Téléchargement de « \(name) »…"
        busy = true
        do {
            var req = URLRequest(url: u)
            req.timeoutInterval = 60
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                status = "Le serveur a répondu \(h.statusCode)."
                busy = false
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            let parsed = AdBlocker.parseABP(text)
            let count = parsed.domains.count + parsed.thirdPartyDomains.count + parsed.selectors.count
            var item = FilterList(name: name, url: url)
            if let i = lists.firstIndex(where: { $0.url == url }) { item = lists[i] }
            item.updated = Date()
            item.ruleCount = count
            try data.write(to: AdBlocker.fileURL(item.id), options: .atomic)
            if let i = lists.firstIndex(where: { $0.id == item.id }) { lists[i] = item } else { lists.append(item) }
            saveLists()
            busy = false
            rebuild()
        } catch {
            status = "Échec : \(error.localizedDescription)"
            busy = false
        }
    }

    @MainActor
    func refreshAll() async {
        for l in lists { await addList(name: l.name, url: l.url) }
    }

    func setEnabled(_ l: FilterList, _ on: Bool) {
        if let i = lists.firstIndex(where: { $0.id == l.id }) { lists[i].enabled = on }
        saveLists()
        rebuild()
    }

    func remove(_ l: FilterList) {
        try? FileManager.default.removeItem(at: AdBlocker.fileURL(l.id))
        lists.removeAll { $0.id == l.id }
        saveLists()
        rebuild()
    }
}
