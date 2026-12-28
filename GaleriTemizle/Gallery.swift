import Photos
import SwiftUI
import UIKit

/// Galeriyi okur, sırayı tutar, resimleri önceden yükler.
@MainActor
final class Gallery: ObservableObject {
    @Published var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var queue: [PHAsset] = []
    @Published private(set) var pos = 0
    @Published private(set) var history: [Decision] = []
    @Published private(set) var filter: Int
    @Published private(set) var trashCount: Int
    @Published private(set) var sort: Int
    @Published private(set) var dateRange: ClosedRange<Date>?
    @Published private(set) var sinceCleanup: Bool
    @Published private(set) var showKept: Bool
    @Published private(set) var lastCleanup: Date?
    /// Bu açılışta kalıcı silinen yer (bayt).
    @Published private(set) var sessionFreed: Int64 = 0
    @Published private(set) var sessionDeleted = 0
    /// Ön karttaki öğenin boyutu (bayt), bilgi satırı için.
    @Published private(set) var currentBytes: Int64?
    private var bytesFor: String?
    @Published private(set) var deletedCount: Int
    @Published private(set) var freedBytes: Int64
    @Published private(set) var loaded = false
    @Published private(set) var images: [String: UIImage] = [:]
    @Published var toast: String?
    /// iPhone'un, aslı yalnızca iCloud'da duran öğeleri kullanıcının kendi iCloud'undan indirmesine izin.
    /// Kapalıyken yalnızca telefondaki dosyalar kullanılır.
    nonisolated static let allowICloud = false
    /// Net hâli alınamayan öğeler (aslı iCloud'da ya da indirme başarısız).
    @Published private(set) var unavailable: Set<String> = []
    /// Net hâli şu an iCloud'dan inen öğeler.
    @Published private(set) var downloading: Set<String> = []
    /// Net hâli gelmiş öğeler; önizlemede kalanlar yeniden istenir.
    private var sharp: Set<String> = []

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
        o.isNetworkAccessAllowed = Gallery.allowICloud
        return o
    }()

    init() {
        let s = Store()
        store = s
        filter = s.filter
        trashCount = s.trash.count
        sort = s.sort
        dateRange = s.dateRange
        sinceCleanup = s.sinceCleanup
        showKept = s.showKept
        lastCleanup = s.lastCleanup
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
        let sort = sort
        let range = effectiveRange
        let f = filter
        Task.detached(priority: .userInitiated) {
            var all = Gallery.fetchAll(oldestFirst: sort == 1, range: range)
            if sort == 2 {
                // En büyük önce: önce filtreye uyanları ayıkla, sonra boyutlarını telefonda ölç.
                all = all.filter { Gallery.matches($0, filter: f) }
                let sized = all.map { ($0, assetBytes($0)) }
                all = sized.sorted { $0.1 > $1.1 }.map { $0.0 }
            }
            await MainActor.run {
                // Bu arada ayar değiştiyse eski sonucu kullanma.
                guard self.sort == sort, self.filter == f, self.effectiveRange == range else { return }
                self.apply(all)
            }
        }
    }

    /// Kullanılan tarih aralığı: "son temizlikten beri" ya da seçilen aralık.
    var effectiveRange: ClosedRange<Date>? {
        if sinceCleanup, let d = lastCleanup { return d...Date.distantFuture }
        return dateRange
    }

    nonisolated private static func fetchAll(oldestFirst: Bool, range: ClosedRange<Date>?) -> [PHAsset] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: oldestFirst)]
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

    nonisolated static func matches(_ a: PHAsset, filter: Int) -> Bool {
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
        let kept = showKept ? [] : store.kept
        let later = store.later
        let open = all.filter {
            Gallery.matches($0, filter: filter) && !kept.contains($0.localIdentifier) && !trash.contains($0.localIdentifier)
        }
        // "Sonra" denilenler en sona.
        queue = open.filter { !later.contains($0.localIdentifier) } + open.filter { later.contains($0.localIdentifier) }
        pos = 0
        trashCount = store.trash.count
        loaded = true
        prefetch()
    }

    // MARK: - Kararlar

    func decide(_ kind: Decision.Kind) {
        guard let a = current else { return }
        let id = a.localIdentifier
        let wasLater = store.later.contains(id)
        switch kind {
        case .trash: store.toTrash(id)
        case .keep: store.keep(id)
        case .favorite:
            store.keep(id)
            if !a.isFavorite { setFavorite(a, true) }
        case .later:
            store.setLater(id, true)
            queue.append(a)
        }
        history.append(Decision(asset: a, kind: kind, wasFavorite: a.isFavorite, wasLater: wasLater))
        pos += 1
        trashCount = store.trash.count
        prefetch()
        if kind == .favorite { show("★ Favorilere eklendi") }
        if kind == .later { show("Sona alındı") }
    }

    func undo() {
        guard let d = history.popLast() else { return }
        let id = d.asset.localIdentifier
        store.forget(id)
        if d.kind == .favorite && !d.wasFavorite { setFavorite(d.asset, false) }
        if d.kind == .later, let i = queue.lastIndex(where: { $0.localIdentifier == id }), i >= pos {
            queue.remove(at: i)
        }
        store.setLater(id, d.wasLater)
        queue.insert(d.asset, at: pos)
        trashCount = store.trash.count
        prefetch()
        show("Geri alındı")
    }

    private func setFavorite(_ a: PHAsset, _ on: Bool) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest(for: a).isFavorite = on
        }) { ok, _ in
            if !ok { Task { @MainActor in self.show("Favori ayarlanamadı") } }
        }
    }

    func setFilter(_ f: Int) {
        guard f != filter else { return }
        filter = f
        store.filter = f
        reload()
    }

    func setSort(_ v: Int) {
        guard v != sort else { return }
        sort = v
        store.sort = v
        if v == 2 { loaded = false }   // boyut ölçümü biraz sürebilir
        reload()
    }

    func setShowKept(_ on: Bool) {
        guard on != showKept else { return }
        showKept = on
        store.showKept = on
        reload()
    }

    func setSinceCleanup(_ on: Bool) {
        guard on != sinceCleanup else { return }
        sinceCleanup = on
        store.sinceCleanup = on
        if on { dateRange = nil; store.dateRange = nil }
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
        guard r != dateRange || sinceCleanup else { return }
        dateRange = r
        store.dateRange = r
        sinceCleanup = false
        store.sinceCleanup = false
        reload()
    }

    /// Kalıcı silmeden sonra sayaçları günceller.
    func addDeleted(count: Int, bytes: Int64) {
        store.addDeleted(count: count, bytes: bytes)
        deletedCount = store.deletedCount
        freedBytes = store.freedBytes
        lastCleanup = store.lastCleanup
        sessionDeleted += count
        sessionFreed += bytes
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
        if let c = current, bytesFor != c.localIdentifier {
            bytesFor = c.localIdentifier
            currentBytes = nil
            let id = c.localIdentifier
            Task.detached(priority: .utility) {
                let b = assetBytes(c)
                await MainActor.run { if self.bytesFor == id { self.currentBytes = b } }
            }
        }
        let window = Array(queue[min(pos, queue.count)..<min(pos + 3, queue.count)])
        let wanted = Set(window.map { $0.localIdentifier })

        for (id, req) in requests where !wanted.contains(id) {
            manager.cancelImageRequest(req)
            requests[id] = nil
        }
        images = images.filter { wanted.contains($0.key) }
        sharp.formIntersection(wanted)
        downloading.formIntersection(wanted)
        unavailable.formIntersection(wanted)

        for a in window where !sharp.contains(a.localIdentifier) && requests[a.localIdentifier] == nil {
            let id = a.localIdentifier
            let options = imageOptions.copy() as! PHImageRequestOptions
            // Yalnızca iCloud'dan indirme olunca çağrılır.
            options.progressHandler = { [weak self] _, _, _, _ in
                Task { @MainActor in
                    guard let self, self.requests[id] != nil, !self.downloading.contains(id) else { return }
                    self.unavailable.remove(id)
                    self.downloading.insert(id)
                }
            }
            requests[id] = manager.requestImage(for: a, targetSize: targetSize, contentMode: .aspectFit,
                                                options: options) { [weak self] img, info in
                if (info?[PHImageCancelledKey] as? Bool) == true { return }
                guard let img else {
                    // Net hâli gelmedi: isteği kapat ki sonra yeniden denenebilsin.
                    Task { @MainActor in
                        guard let self, self.requests[id] != nil else { return }
                        self.requests[id] = nil
                        self.downloading.remove(id)
                        self.unavailable.insert(id)
                    }
                    return
                }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                Task { @MainActor in
                    guard let self, self.requests[id] != nil || self.images[id] != nil else { return }
                    // Tam kalite gelmişse önizlemeyle ezme.
                    if degraded, let old = self.images[id], old.size.width >= img.size.width { return }
                    self.images[id] = img
                    if !degraded {
                        self.requests[id] = nil
                        self.sharp.insert(id)
                        self.downloading.remove(id)
                        self.unavailable.remove(id)
                    }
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

/// Bir kaydırma kararı (geri alma için saklanır).
struct Decision {
    enum Kind { case trash, keep, favorite, later }
    let asset: PHAsset
    let kind: Kind
    let wasFavorite: Bool
    let wasLater: Bool
}
