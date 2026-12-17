import SwiftUI

/// Commandes de la caméra virtuelle pendant un appel : relancer, avancer, cadrer.
struct VCamPanel: View {
    @ObservedObject var model: BrowserModel
    var onClose: () -> Void = {}

    private func fmt(_ t: Double) -> String {
        let s = Int(max(0, t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        let st = model.vcamState
        VStack(spacing: 8) {
            HStack {
                Label("Caméra virtuelle", systemImage: "film").font(.caption.weight(.semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }
            HStack(spacing: 14) {
                Button { model.vcamRestart() } label: { Image(systemName: "backward.end.fill") }
                Button { model.vcamToggle() } label: { Image(systemName: st.paused ? "play.fill" : "pause.fill") }
                Text(fmt(model.vcamSeeking ? model.vcamSeekValue : st.t)).font(.caption.monospacedDigit())
                Slider(value: Binding(
                    get: { model.vcamSeeking ? model.vcamSeekValue : st.t },
                    set: { model.vcamSeekValue = $0 }),
                       in: 0...max(st.d, 1),
                       onEditingChanged: { editing in
                    if editing { model.vcamSeeking = true }
                    else { model.vcamSeek(model.vcamSeekValue); model.vcamSeeking = false }
                })
                Text(fmt(st.d)).font(.caption.monospacedDigit())
                Button { model.vcamSetLoop(!st.loop) } label: {
                    Image(systemName: "repeat").foregroundStyle(st.loop ? Color.orange : Color.secondary)
                }
            }
            HStack(spacing: 8) {
                Picker("", selection: Binding(get: { st.fit }, set: { model.vcamSet(fit: $0) })) {
                    Text("Ajuster").tag("fit")
                    Text("Remplir").tag("fill")
                }.pickerStyle(.segmented).frame(width: 170)
                Spacer()
                Button("Réinitialiser") { model.vcamSet(fit: "fit", zoom: 1, x: 0, y: 0) }.font(.caption)
                Toggle("Aperçu", isOn: Binding(get: { st.preview }, set: { model.vcamPreview($0) }))
                    .labelsHidden()
                Text("Aperçu").font(.caption)
            }
            slider("Zoom", value: st.zoom, range: 0.3...3) { model.vcamSet(zoom: $0) }
            slider("← →", value: st.x, range: -1...1) { model.vcamSet(x: $0) }
            slider("↑ ↓", value: st.y, range: -1...1) { model.vcamSet(y: $0) }
            if !st.ready {
                Text("La caméra virtuelle n'est pas encore utilisée par la page : ouvre la caméra sur le site.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 8)
    }

    private func slider(_ label: String, value: Double, range: ClosedRange<Double>,
                        set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label).font(.caption).frame(width: 40, alignment: .leading)
            Slider(value: Binding(get: { value }, set: set), in: range)
        }
    }
}
