import Photos
import SwiftUI

/// Uygulama içi çöp kutusu. "Hepsini sil" iPhone'un kendi onay penceresini açar.
struct TrashView: View {
    @ObservedObject var g: Gallery
    @Environment(\.dismiss) private var dismiss
    @State private var assets: [PHAsset] = []
    @State private var note: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 44, height: 44)
                        .background(Palette.grey, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                Text("Çöp kutusu (\(assets.count))")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
            }
            Text("Geri almak istediğin fotoğraf veya videoya dokun. Videolarda ▶ işareti var.")
                .font(.footnote)
                .foregroundColor(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)

            if assets.isEmpty {
                Spacer()
                Text(note ?? "Çöp kutusu boş.").font(.system(size: 19))
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(assets, id: \.localIdentifier) { a in
                            Thumb(asset: a, manager: g.manager)
                                .onTapGesture { restore(a) }
                        }
                    }
                }
                if let note {
                    Text(note).font(.subheadline).foregroundColor(Palette.muted)
                }
                HStack(spacing: 12) {
                    PillButton(title: "Hepsini geri al", color: Palette.grey) { restoreAll() }
                    PillButton(title: "Hepsini sil", color: Palette.red) { deleteAll() }
                }
            }
        }
        .padding(16)
        .foregroundColor(.white)
        .background(Palette.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    private func load() {
        let ids = g.store.trash
        guard !ids.isEmpty else { assets = []; return }
        let r = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var byId: [String: PHAsset] = [:]
        r.enumerateObjects { a, _, _ in byId[a.localIdentifier] = a }
        // En son çöpe atılan en üstte.
        assets = ids.reversed().compactMap { byId[$0] }
    }

    private func restore(_ a: PHAsset) {
        g.store.forget(a.localIdentifier)
        assets.removeAll { $0.localIdentifier == a.localIdentifier }
        note = "Geri alındı"
    }

    private func restoreAll() {
        let n = assets.count
        g.store.setTrash([])
        assets = []
        note = "\(n) öğe geri alındı"
    }

    private func deleteAll() {
        let toDelete = assets
        guard !toDelete.isEmpty else { return }
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets(toDelete as NSArray)
        }) { ok, _ in
            Task { @MainActor in
                if ok {
                    let gone = Set(toDelete.map { $0.localIdentifier })
                    g.store.setTrash(g.store.trash.filter { !gone.contains($0) })
                    assets = []
                    note = "\(toDelete.count) öğe silindi.\nFotoğraflar > Son Silinenler'de 30 gün durur."
                }
                // Vazgeç'e basıldıysa hiçbir şey değişmez.
            }
        }
    }
}

private struct Thumb: View {
    let asset: PHAsset
    let manager: PHImageManager
    @State private var image: UIImage?

    var body: some View {
        Palette.card
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if asset.mediaType == .video {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.white)
                        .padding(6)
                        .background(.black.opacity(0.6), in: Circle())
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
            .onAppear(perform: request)
    }

    private func request() {
        guard image == nil else { return }
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false
        let px = 360.0
        manager.requestImage(for: asset, targetSize: CGSize(width: px, height: px),
                             contentMode: .aspectFill, options: o) { img, _ in
            guard let img else { return }
            Task { @MainActor in image = img }
        }
    }
}
