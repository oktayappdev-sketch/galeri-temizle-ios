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
    @Published private(set) var newestFirst: Bool
    @Published private(set) var dateRange: ClosedRange<Date>?
    @Published private(set) var deletedCount: Int
    @Published private(set) var freedBytes: Int64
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
        newestFirst = s.newestFirst
        dateRange = s.dateRange
        deletedCount = s.deletedCount
        freedBytes = s.freedBytes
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
        let newest = newestFirst
        let range = dateRange
        Task.detached(priority: .userInitiated) {
            let all = Gallery.fetchAll(newestFirst: newest, range: range)
            await MainActor.run { self.apply(all) }
        }
    }

    nonisolated private static func fetchAll(newestFirst: Bool, range: ClosedRange<Date>?) -> [PHAsset] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: !newestFirst)]
        let types = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        if let range {
            let dates = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                    range.lowerBound as NSDate, range.upperBound as NSDate)
            o.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [types, dates])
        } else {
            o.predicate = types
        }
        let r = PHAsset.fetchAssets(with: o)
        var out: [PHAsset] = []
        out.reserveCapacity(r.count)
        r.enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    private func matches(_ a: PHAsset) -> Bool {
        let shot = a.mediaSubtypes.contains(.photoScreenshot)
        switch filter {
        case 0: return a.mediaType == .image && !shot
        case 1: return a.mediaType == .video
        case 3: return a.mediaType == .image && shot
        default: return true
        }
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

    func setNewestFirst(_ v: Bool) {
        guard v != newestFirst else { return }
        newestFirst = v
        store.newestFirst = v
        reload()
    }

    /// Tarih aralığını ayarlar; günler tam alınır (başlangıç gününün başı, bitiş gününün sonu).
    func setDateRange(from: Date?, to: Date?) {
        var r: ClosedRange<Date>?
        if let from, let to {
            let cal = Calendar.current
            let a = cal.startOfDay(for: min(from, to))
            let endDay = cal.startOfDay(for: max(from, to))
            let b = cal.date(byAdding: DateComponents(day: 1, second: -1), to: endDay) ?? endDay
            r = a...b
        }
        guard r != dateRange else { return }
        dateRange = r
        store.dateRange = r
        reload()
    }

    /// Kalıcı silmeden sonra sayaçları günceller.
    func addDeleted(count: Int, bytes: Int64) {
        store.addDeleted(count: count, bytes: bytes)
        deletedCount = store.deletedCount
        freedBytes = store.freedBytes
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

/// Bir öğenin telefonda kapladığı yer (bayt). İnternete çıkmaz.
func assetBytes(_ a: PHAsset) -> Int64 {
    PHAssetResource.assetResources(for: a).reduce(Int64(0)) { sum, r in
        sum + ((r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
    }
}

func formatBytes(_ b: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowedUnits = [.useMB, .useGB]
    return f.string(fromByteCount: b)
}
