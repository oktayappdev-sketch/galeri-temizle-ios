import Photos
import SwiftUI
import UIKit

/// Galeriyi okur, sırayı tutar, resimleri önceden yükler.
@MainActor
final class Gallery: ObservableObject {
    @Published var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var queue: [PHAsset] = []
    @Published private(set) var pos = 0
    @Published private(set) var history: [PHAsset] = []
    @Published private(set) var filter: Int
    @Published private(set) var trashCount: Int
    @Published private(set) var loaded = false
    @Published private(set) var images: [String: UIImage] = [:]
    @Published var toast: String?
    /// Yalnızca iCloud'da olan (telefona indirilmemiş) öğeler: internet kullanmadığımız için gösterilemez.
    @Published private(set) var cloudOnly: Set<String> = []

    let store: Store
    let manager = PHCachingImageManager()
    private var requests: [String: PHImageRequestID] = [:]
    private var caching: [PHAsset] = []
    private var toastTask: Task<Void, Never>?

    /// Ekran çözünürlüğünde (piksel) yüklenir: kalite kaybı olmadan, hızlı.
    let targetSize: CGSize = {
        let b = UIScreen.main.nativeBounds.size
        return CGSize(width: min(b.width, b.height), height: max(b.width, b.height))
    }()

    private let imageOptions: PHImageRequestOptions = {
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic   // önce hızlı önizleme, hemen ardından tam kalite
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false  // internet yok: yalnızca telefondaki dosyalar
        return o
    }()

    init() {
        let s = Store()
        store = s
        filter = s.filter
        trashCount = s.trash.count
        manager.allowsCachingHighQualityImages = true
    }

    var canRead: Bool { auth == .authorized || auth == .limited }
    var current: PHAsset? { pos < queue.count ? queue[pos] : nil }
    var next: PHAsset? { pos + 1 < queue.count ? queue[pos + 1] : nil }
    var remaining: Int { max(0, queue.count - pos) }

    // MARK: - İzin

    func requestAccess() {
        Task {
            let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            auth = s
            if canRead { reload() }
        }
    }

    func refreshAuth() {
        auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    // MARK: - Veri

    func reload() {
        guard canRead else { return }
        Task.detached(priority: .userInitiated) {
            let all = Gallery.fetchAll()
            await MainActor.run { self.apply(all) }
        }
    }

    nonisolated private static func fetchAll() -> [PHAsset] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                  PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let r = PHAsset.fetchAssets(with: o)
        var out: [PHAsset] = []
        out.reserveCapacity(r.count)
        r.enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    private func matches(_ a: PHAsset) -> Bool {
        filter == 2 || (filter == 1) == (a.mediaType == .video)
    }

    private func apply(_ all: [PHAsset]) {
        // Artık var olmayanları çöpten çıkar (yalnızca tam erişimde; sınırlı erişimde görünmeyenler silinmiş sayılmaz).
        let ids = Set(all.map { $0.localIdentifier })
        if auth == .authorized {
            let clean = store.trash.filter { ids.contains($0) }
            if clean.count != store.trash.count { store.setTrash(clean) }
        }
        let trash = Set(store.trash)
        let kept = store.kept
        queue = all.filter { matches($0) && !kept.contains($0.localIdentifier) && !trash.contains($0.localIdentifier) }
        pos = 0
        trashCount = store.trash.count
        loaded = true
        prefetch()
    }

    // MARK: - Kararlar

    /// dir < 0: çöpe, dir > 0: tut
    func decide(_ dir: Int) {
        guard let a = current else { return }
        if dir < 0 { store.toTrash(a.localIdentifier) } else { store.keep(a.localIdentifier) }
        history.append(a)
        pos += 1
        trashCount = store.trash.count
        prefetch()
    }

    func undo() {
        guard let a = history.popLast() else { return }
        store.forget(a.localIdentifier)
        queue.insert(a, at: pos)
        trashCount = store.trash.count
        prefetch()
        show("Geri alındı")
    }

    func setFilter(_ f: Int) {
        guard f != filter else { return }
        filter = f
        store.filter = f
        reload()
    }

    func showKeptAgain() {
        store.clearKept()
        history.removeAll()
        reload()
    }

    func trashChanged() {
        trashCount = store.trash.count
        reload()
    }

    // MARK: - Önceden yükleme

    /// Şu anki ve sonraki iki kartı tam kalitede yükler, sonraki üçünü de önbelleğe alır.
    private func prefetch() {
        let window = Array(queue[min(pos, queue.count)..<min(pos + 3, queue.count)])
        let wanted = Set(window.map { $0.localIdentifier })

        for (id, req) in requests where !wanted.contains(id) {
            manager.cancelImageRequest(req)
            requests[id] = nil
        }
        images = images.filter { wanted.contains($0.key) }

        for a in window where images[a.localIdentifier] == nil && requests[a.localIdentifier] == nil {
            let id = a.localIdentifier
            requests[id] = manager.requestImage(for: a, targetSize: targetSize, contentMode: .aspectFit,
                                                options: imageOptions) { [weak self] img, info in
                guard let img else {
                    if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
                        Task { @MainActor in self?.cloudOnly.insert(id) }
                    }
                    return
                }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                Task { @MainActor in
                    guard let self, self.requests[id] != nil || self.images[id] != nil else { return }
                    // Tam kalite gelmişse önizlemeyle ezme.
                    if degraded, let old = self.images[id], old.size.width >= img.size.width { return }
                    self.images[id] = img
                    if !degraded { self.requests[id] = nil }
                }
            }
        }

        let ahead = Array(queue[min(pos + 3, queue.count)..<min(pos + 6, queue.count)])
        let stop = caching.filter { c in !ahead.contains { $0.localIdentifier == c.localIdentifier } }
        if !stop.isEmpty {
            manager.stopCachingImages(for: stop, targetSize: targetSize, contentMode: .aspectFit, options: imageOptions)
        }
        if !ahead.isEmpty {
            manager.startCachingImages(for: ahead, targetSize: targetSize, contentMode: .aspectFit, options: imageOptions)
        }
        caching = ahead
    }

    // MARK: - Bildirim

    func show(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }
}
