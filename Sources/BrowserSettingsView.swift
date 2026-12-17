import SwiftUI

@MainActor
struct BrowserSettingsView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var adblock = AdBlocker.shared
    @ObservedObject private var scripts = UserScriptStore.shared
    @ObservedObject private var store: BrowserStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("bSearchEngine") private var engine = SearchEngine.duckduckgo.rawValue
    @AppStorage("bSuggestions") private var suggestions = true
    @AppStorage("bAdblock") private var adOn = true
    @AppStorage("bTrackers") private var trackersOn = true
    @AppStorage("bCosmetic") private var cosmeticOn = true
    @AppStorage("bCookieBanners") private var cookieOn = true
    @AppStorage("bHTTPS") private var httpsOn = true
    @AppStorage("bAutoHide") private var autoHide = true
    @AppStorage("bDesktopDefault") private var desktopDefault = false
    @AppStorage("bLocOn") private var locOn = false
    @AppStorage("bLocPlace") private var locPlace = "Paris"
    @AppStorage("bLocTZ") private var locTZ = true
    @AppStorage("bLocLang") private var locLang = true
    @AppStorage("bLocLat") private var locLat = 48.8566
    @AppStorage("bLocLon") private var locLon = 2.3522
    @AppStorage("bLocCustomTZ") private var locCustomTZ = "Europe/Paris"
    @AppStorage("bLocCustomLang") private var locCustomLang = "fr-FR"

    @State private var listURL = ""
    @State private var confirmData = false
    @State private var showNewSpace = false

    init(model: BrowserModel) {
        _model = ObservedObject(wrappedValue: model)
        _store = ObservedObject(wrappedValue: model.store)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Recherche") {
                    Picker("Moteur de recherche", selection: $engine) {
                        ForEach(SearchEngine.allCases) { e in Text(e.name).tag(e.rawValue) }
                    }
                    Toggle("Suggestions de recherche", isOn: $suggestions)
                    Text("Raccourcis : !yt vidéo, !w sujet (Wikipédia), !gh projet, !maps lieu… tape-les dans la barre d'adresse.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Bouclier") {
                    Toggle("Bloquer les publicités", isOn: $adOn)
                    Toggle("Bloquer les pisteurs", isOn: $trackersOn)
                    Toggle("Masquer les encarts publicitaires", isOn: $cosmeticOn)
                    Toggle("Masquer les bandeaux de cookies", isOn: $cookieOn)
                    Toggle("Forcer HTTPS quand c'est possible", isOn: $httpsOn)
                    if !adblock.status.isEmpty {
                        HStack(spacing: 8) {
                            if adblock.busy { ProgressView() }
                            Text(adblock.status).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .onChange(of: adOn) { _, _ in adblock.rebuild() }
                .onChange(of: trackersOn) { _, _ in adblock.rebuild() }
                .onChange(of: cosmeticOn) { _, _ in adblock.rebuild() }
                .onChange(of: cookieOn) { _, _ in adblock.rebuild() }

                Section {
                    ForEach(adblock.lists) { l in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l.name)
                                Text("\(l.ruleCount) règles" + (l.updated.map { " · mise à jour " + $0.formatted(date: .abbreviated, time: .omitted) } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { l.enabled }, set: { adblock.setEnabled(l, $0) })).labelsHidden()
                        }
                        .swipeActions {
                            Button(role: .destructive) { adblock.remove(l) } label: { Label("Supprimer", systemImage: "trash") }
                        }
                    }
                    ForEach(AdBlocker.presets.filter { p in !adblock.lists.contains(where: { $0.url == p.url }) }, id: \.url) { p in
                        Button {
                            Task { await adblock.addList(name: p.name, url: p.url) }
                        } label: { Label("Ajouter « \(p.name) »", systemImage: "plus.circle") }
                        .disabled(adblock.busy)
                    }
                    HStack {
                        TextField("Adresse d'une liste (https://…)", text: $listURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Button("Ajouter") {
                            let u = listURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            listURL = ""
                            Task { await adblock.addList(name: SiteInfo.displayHost(u), url: u) }
                        }
                        .disabled(listURL.isEmpty || adblock.busy)
                    }
                    if !adblock.lists.isEmpty {
                        Button { Task { await adblock.refreshAll() } } label: { Label("Mettre à jour les listes", systemImage: "arrow.clockwise") }
                            .disabled(adblock.busy)
                    }
                } header: {
                    Text("Listes de filtres")
                } footer: {
                    Text("Ces listes (format Adblock Plus) sont converties en règles natives WebKit : le blocage se fait dans le système, rien n'est envoyé à un serveur. Une liste très grosse peut être raccourcie.")
                }

                Section("Sites sans bouclier") {
                    let off = Prefs.shieldOff
                    if off.isEmpty {
                        Text("Aucun. Touche l'icône bouclier de la barre d'adresse pour couper la protection sur un site.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(off, id: \.self) { h in
                        Text(h).swipeActions {
                            Button(role: .destructive) {
                                Prefs.shieldOff = Prefs.shieldOff.filter { $0 != h }
                                adblock.rebuild()
                            } label: { Label("Retirer", systemImage: "trash") }
                        }
                    }
                }

                Section {
                    Toggle("Simuler une autre localisation", isOn: $locOn)
                    if locOn {
                        Picker("Lieu", selection: $locPlace) {
                            ForEach(Geo.places) { p in Text(p.name).tag(p.name) }
                            Text("Autre (coordonnées)").tag(Geo.customName)
                        }
                        if locPlace == Geo.customName {
                            HStack {
                                Text("Latitude")
                                TextField("48.8566", value: $locLat, format: .number)
                                    .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                            }
                            HStack {
                                Text("Longitude")
                                TextField("2.3522", value: $locLon, format: .number)
                                    .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                            }
                            HStack {
                                Text("Fuseau")
                                TextField("Europe/Paris", text: $locCustomTZ)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
                            }
                            HStack {
                                Text("Langue")
                                TextField("fr-FR", text: $locCustomLang)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
                            }
                        }
                        Toggle("Adapter aussi le fuseau horaire", isOn: $locTZ)
                        Toggle("Adapter aussi la langue du navigateur", isOn: $locLang)
                    }
                } header: {
                    Text("Localisation")
                } footer: {
                    Text("Les sites qui demandent ta position, ton fuseau horaire ou ta langue reçoivent ceux du lieu choisi. Ton adresse IP ne change pas : un site qui te situe grâce à elle (la plupart des sites de chat ou de rencontre) verra toujours ton vrai pays. Seul un VPN peut changer ça. S'applique après rechargement de la page.")
                }

                Section("Affichage") {
                    Toggle("Masquer la barre en faisant défiler", isOn: $autoHide)
                    Toggle("Version ordinateur par défaut", isOn: $desktopDefault)
                }

                Section {
                    NavigationLink {
                        UserScriptsListView(store: scripts)
                    } label: {
                        HStack {
                            Label("Scripts utilisateur", systemImage: "puzzlepiece.extension")
                            Spacer()
                            Text("\(scripts.scripts.filter { $0.enabled }.count)/\(scripts.scripts.count)").foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Extensions")
                } footer: {
                    Text("Les extensions Chrome ou Safari ne peuvent pas fonctionner dans une app iOS (Apple ne l'autorise pas). L'équivalent : les scripts utilisateur au format Tampermonkey / Greasemonkey (.user.js), qui modifient les pages à ta guise.")
                }

                Section("Espaces") {
                    ForEach(store.spaces) { sp in
                        HStack {
                            Image(systemName: sp.symbol).foregroundStyle(sp.color).frame(width: 28)
                            Text(sp.name)
                            Spacer()
                            if sp.isPrivate { Text("privé").font(.caption).foregroundStyle(.secondary) }
                            if sp.isDefault { Text("par défaut").font(.caption).foregroundStyle(.secondary) }
                        }
                        .swipeActions {
                            if !sp.isDefault && !sp.isPrivate {
                                Button(role: .destructive) { model.deleteSpace(sp) } label: { Label("Supprimer", systemImage: "trash") }
                            }
                        }
                    }
                    Button { showNewSpace = true } label: { Label("Nouvel espace", systemImage: "plus.circle") }
                    Text("Chaque espace a ses propres cookies et connexions (par exemple « Travail », « Dessin »). Les onglets privés ne laissent aucune trace.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Données") {
                    Button("Effacer l'historique", role: .destructive) { store.clearHistory() }
                    Button("Effacer la session privée", role: .destructive) { model.endPrivateSession() }
                    Button("Effacer cookies et cache de l'espace Perso", role: .destructive) { confirmData = true }
                }
            }
            .navigationTitle("Navigateur")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("OK") { dismiss() }.bold() } }
            .confirmationDialog("Tu seras déconnecté des sites.", isPresented: $confirmData, titleVisibility: .visible) {
                Button("Effacer", role: .destructive) { model.clearBrowsingData() }
                Button("Annuler", role: .cancel) {}
            }
            .sheet(isPresented: $showNewSpace) { NewSpaceView(store: store) }
        }
    }
}

struct NewSpaceView: View {
    @ObservedObject var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = "briefcase.fill"
    @State private var colorIndex = 2

    private let symbols = ["briefcase.fill", "paintbrush.fill", "gamecontroller.fill", "book.fill", "cart.fill", "house.fill", "graduationcap.fill", "music.note", "heart.fill", "airplane"]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nom de l'espace", text: $name)
                Section("Icône") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
                        ForEach(symbols, id: \.self) { s in
                            Image(systemName: s)
                                .font(.title2)
                                .frame(width: 44, height: 44)
                                .background(symbol == s ? SpacePalette.color(colorIndex).opacity(0.25) : Color.clear, in: Circle())
                                .onTapGesture { symbol = s }
                        }
                    }
                }
                Section("Couleur") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 10) {
                        ForEach(0..<SpacePalette.colors.count, id: \.self) { i in
                            Circle().fill(SpacePalette.color(i))
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(Color.primary, lineWidth: colorIndex == i ? 3 : 0))
                                .onTapGesture { colorIndex = i }
                        }
                    }
                }
            }
            .navigationTitle("Nouvel espace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Créer") {
                        store.addSpace(name: name.trimmingCharacters(in: .whitespaces), symbol: symbol, colorIndex: colorIndex)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct UserScriptsListView: View {
    @ObservedObject var store: UserScriptStore
    @State private var editing: UserScript?
    @State private var creating = false
    @State private var importURL = ""
    @State private var message = ""
    @State private var importing = false

    var body: some View {
        List {
            Section {
                if store.scripts.isEmpty {
                    Text("Aucun script. Ajoute-en un depuis la bibliothèque ci-dessous, colle une adresse, ou écris le tien.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(store.scripts) { s in
                    HStack {
                        Button { editing = s } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).foregroundStyle(.primary)
                                Text(s.matches.isEmpty ? "Tous les sites" : s.matches.joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { s.enabled }, set: { _ in store.toggle(s) })).labelsHidden()
                    }
                }
                .onDelete { store.remove(at: $0) }
                Button { creating = true } label: { Label("Écrire un script", systemImage: "square.and.pencil") }
            } footer: {
                Text("Un changement s'applique aux pages ouvertes après rechargement.")
            }

            Section("Importer") {
                HStack {
                    TextField("Adresse d'un fichier .user.js", text: $importURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Importer") {
                        let u = importURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        importing = true
                        Task {
                            message = await store.importFrom(url: u)
                            importing = false
                            importURL = ""
                        }
                    }
                    .disabled(importURL.isEmpty || importing)
                }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }

            Section("Bibliothèque") {
                ForEach(UserScriptStore.library) { t in
                    let added = store.scripts.contains(where: { $0.name == t.name })
                    Button {
                        if !added { _ = store.upsert(code: t.code, fallbackName: t.name) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.name).foregroundStyle(.primary)
                                Text(t.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                                .foregroundStyle(added ? Color.green : Color.accentColor)
                        }
                    }
                }
            }
        }
        .navigationTitle("Scripts utilisateur")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { s in UserScriptEditor(store: store, script: s) }
        .sheet(isPresented: $creating) {
            UserScriptEditor(store: store, script: UserScript(name: "Nouveau script", code: UserScriptStore.blankTemplate))
        }
    }
}

struct UserScriptEditor: View {
    @ObservedObject var store: UserScriptStore
    let script: UserScript
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""

    var body: some View {
        NavigationStack {
            TextEditor(text: $code)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 8)
                .navigationTitle(script.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Annuler") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Enregistrer") {
                            let exists = store.scripts.contains(where: { $0.id == script.id })
                            _ = store.upsert(id: exists ? script.id : nil, code: code, fallbackName: script.name)
                            dismiss()
                        }
                        .bold()
                    }
                }
        }
        .onAppear { code = script.code }
    }
}
