import SwiftUI

/// Albüm süzgeci: birden fazla albüm işaretlenebilir. Seçim pencere kapanınca uygulanır.
struct AlbumSheet: View {
    @ObservedObject var g: Gallery
    var onApply: (Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String>

    init(g: Gallery, onApply: @escaping (Set<String>) -> Void) {
        self.g = g
        self.onApply = onApply
        _picked = State(initialValue: g.sources)
    }

    private var all: Set<String> { Set(g.filterAlbums.map { $0.id }) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Bütün galeri", on: picked.isEmpty) { picked = [] }
                }
                Section {
                    if !g.filterAlbums.isEmpty {
                        row("Hepsi", on: picked == all) { picked = picked == all ? [] : all }
                    }
                    ForEach(g.filterAlbums) { a in
                        row(a.title, on: picked.contains(a.id)) {
                            if picked.remove(a.id) == nil { picked.insert(a.id) }
                        }
                    }
                } header: {
                    Text("Albümler")
                } footer: {
                    if g.auth == .limited {
                        Text("Albümleri görmek için iPhone ayarlarından Fotoğraflar iznini Tam Erişim yap.")
                    } else if g.albums.isEmpty {
                        Text("Henüz albüm yok. Fotoğraflar uygulamasında açtığın albümler burada listelenir.")
                    }
                }
            }
            .navigationTitle("Albüm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bitti") { dismiss() }
                }
            }
        }
        .tint(Palette.green)
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .onAppear {
            g.loadAlbums()
            picked.formIntersection(all)
        }
        .onDisappear { onApply(picked) }
    }

    private func row(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundColor(.white).lineLimit(1)
                Spacer()
                if on { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
