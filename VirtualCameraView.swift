import SwiftUI
import PhotosUI

struct VirtualCameraView: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    @AppStorage("vcamEnabled") private var enabled = false
    @AppStorage("vcamText") private var bannerText = VCamConfig.defaultText
    @AppStorage("vcamCorner") private var corner = "tl"
    @AppStorage("vcamAudio") private var audio = "mic"
    @AppStorage("vcamMirror") private var mirror = false
    @AppStorage("vcamQuality") private var quality = 720

    @State private var picked: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Activer la caméra virtuelle", isOn: $enabled)
                        .disabled(!VCamStore.hasVideo || model.vcamBusy)
                    Text("Quand un site demande la caméra, il reçoit cette vidéo à la place. Seules les pages ouvertes dans l'onglet Navigateur sont concernées.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Vidéo") {
                    PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) {
                        Label(VCamStore.hasVideo ? "Changer de vidéo" : "Choisir une vidéo de la galerie",
                              systemImage: "film")
                    }
                    .disabled(model.vcamBusy)
                    Picker("Qualité diffusée", selection: $quality) {
                        Text("480p (léger)").tag(480)
                        Text("720p (conseillé)").tag(720)
                        Text("1080p").tag(1080)
                    }
                    .disabled(model.vcamBusy)
                    if model.vcamBusy {
                        ProgressView(value: model.vcamProgress)
                        Text("Conversion en cours…").font(.footnote)
                    }
                    Text(model.vcamInfo.isEmpty ? "Aucune vidéo choisie." : model.vcamInfo)
                        .font(.footnote)
                    if VCamStore.hasVideo && !model.vcamBusy {
                        Button("Supprimer la vidéo", role: .destructive) { model.removeVideo() }
                    }
                    Text("La qualité s'applique au moment où tu choisis la vidéo. La vidéo reste sur ton iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Bandeau d'information") {
                    TextField(VCamConfig.defaultText, text: $bannerText)
                        .onChange(of: bannerText) { _, new in
                            if new.count > 40 { bannerText = String(new.prefix(40)) }
                        }
                    Picker("Position", selection: $corner) {
                        Text("Haut gauche").tag("tl")
                        Text("Haut droite").tag("tr")
                        Text("Bas gauche").tag("bl")
                        Text("Bas droite").tag("br")
                    }
                    Text("Ce bandeau est incrusté dans l'image que voient les autres, pour qu'il soit clair qu'il s'agit d'une vidéo enregistrée et non d'un direct. Tu peux changer le texte (40 caractères max, par exemple « Timelapse de mon dessin »), mais pas le retirer : un champ vide remet « Vidéo enregistrée ».")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Options") {
                    Picker("Son", selection: $audio) {
                        Text("Mon micro (en direct)").tag("mic")
                        Text("Son de la vidéo").tag("video")
                        Text("Aucun son").tag("none")
                    }
                    Toggle("Effet miroir", isOn: $mirror)
                }
            }
            .navigationTitle("Caméra virtuelle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .onChange(of: picked) { _, item in
                guard let item = item else { return }
                Task {
                    await model.importVideo(item, quality: quality)
                    picked = nil
                }
            }
        }
    }
}
