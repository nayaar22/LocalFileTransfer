import SwiftUI

struct TabCard: View {
    @ObservedObject var tab: BrowserTab
    let space: Space
    let selected: Bool
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if tab.pinned { Image(systemName: "pin.fill").font(.caption2) }
                Text(tab.displayTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .frame(height: 38)
            .background(Color(.tertiarySystemBackground))

            Color(.secondarySystemBackground)
                .overlay(alignment: .top) {
                    if let img = tab.snapshot {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: tab.isBlank ? "square.grid.2x2" : "globe")
                                .font(.largeTitle)
                                .foregroundStyle(space.color.opacity(0.7))
                            Text(tab.isBlank ? "Accueil" : tab.host).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
        }
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(selected ? space.color : Color.gray.opacity(0.25), lineWidth: selected ? 3 : 1)
        )
    }
}

struct TabSwitcherView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var store: BrowserStore
    @ObservedObject var ui: BrowserUI
    @Environment(\.dismiss) private var dismiss
    @State private var confirmCloseAll = false

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.spaces) { sp in
                        let count = model.tabs.filter { $0.spaceID == sp.id }.count
                        Button { model.switchSpace(sp) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: sp.symbol)
                                Text(sp.name)
                                Text("\(count)").foregroundStyle(.secondary)
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(sp.id == model.activeSpaceID ? sp.color.opacity(0.25) : Color(.secondarySystemBackground), in: Capsule())
                            .overlay(Capsule().stroke(sp.id == model.activeSpaceID ? sp.color : Color.clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if sp.isPrivate {
                                Button(role: .destructive) { model.endPrivateSession() } label: {
                                    Label("Effacer la session privée", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(model.spaceTabs) { tab in
                        TabCard(tab: tab,
                                space: model.space(of: tab),
                                selected: tab.id == model.activeID,
                                onOpen: { model.select(tab); dismiss() },
                                onClose: { model.close(tab) })
                            .contextMenu {
                                Button { model.togglePin(tab) } label: { Label(tab.pinned ? "Désépingler" : "Épingler", systemImage: "pin") }
                                Button { model.duplicate(tab) } label: { Label("Dupliquer", systemImage: "plus.square.on.square") }
                                Menu {
                                    ForEach(store.spaces.filter { $0.id != tab.spaceID }) { sp in
                                        Button { model.move(tab, to: sp) } label: { Label(sp.name, systemImage: sp.symbol) }
                                    }
                                } label: { Label("Déplacer vers un espace", systemImage: "arrow.right.circle") }
                                Button { model.closeOthers(tab) } label: { Label("Fermer les autres", systemImage: "xmark.square") }
                                Button(role: .destructive) { model.close(tab) } label: { Label("Fermer", systemImage: "xmark") }
                            }
                    }
                }
                .padding(16)
            }

            HStack {
                Button(role: .destructive) { confirmCloseAll = true } label: { Text("Tout fermer") }
                Spacer()
                Button { model.newTab(); dismiss() } label: {
                    Image(systemName: "plus").font(.title2.bold())
                        .frame(width: 54, height: 54)
                        .background(Color.accentColor, in: Circle())
                        .foregroundStyle(.white)
                }
                Spacer()
                Button("Terminé") { dismiss() }.bold()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
        .background(Color(.systemBackground))
        .confirmationDialog("Fermer tous les onglets de cet espace ?", isPresented: $confirmCloseAll, titleVisibility: .visible) {
            Button("Tout fermer", role: .destructive) { model.closeAll(in: model.activeSpaceID) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les onglets épinglés sont conservés.")
        }
    }
}
