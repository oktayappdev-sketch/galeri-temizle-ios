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

    /// Her kaydırma yönünün işlemi (Ayarlar'dan değişir).
    @Published private(set) var actions: [SwipeDirection: SwipeAction]
    /// Kullanıcının galeride açtığı, içine ekleme yapılabilen albümler.
    @Published private(set) var albums: [Album] = []
    /// iPhone'un "Ekran Görüntüleri" albümü: süzgeçte seçilir, içine ekleme yapılamaz.
    @Published private(set) var screenshots: Album?
    /// Süzgeç listesinde görünenler.
    var filterAlbums: [Album] { (screenshots.map { [$0] } ?? []) + albums }

    /// Temizlenen albümler. Boş: bütün galeri.
    @Published private(set) var sources: Set<String>
    /// Albüm temizlenirken: hangi öğe seçili albümlerin hangilerinde.
    private var members: [String: [String]] = [:]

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
        actions = Dictionary(uniqueKeysWithValues: SwipeDirection.allCases.map { ($0, s.action($0)) })
        sources = s.sources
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
        loadAlbums()
        dropMissingSources()
        let chosen = sources
        let hiding = hidingAlbums
        let sort = sort
        let range = effectiveRange
        let f = filter
        Task.detached(priority: .userInitiated) {
            let fetched = Gallery.fetchAll(oldestFirst: sort == 1, range: range, albums: chosen)
            var all = fetched.0
            let members = fetched.1
            if sort == 2 {
                // En büyük önce: önce filtreye uyanları ayıkla, sonra boyutlarını telefonda ölç.
                all = all.filter { Gallery.matches($0, filter: f, inAlbums: !chosen.isEmpty) }
                let sized = all.map { ($0, assetBytes($0)) }
                all = sized.sorted { $0.1 > $1.1 }.map { $0.0 }
            }
            // Seçili bir albüm kaydırmaya da atanmışsa içindekiler gizlenmez.
            let hidden = Gallery.assetIds(inAlbums: hiding).filter { id in
                !(members[id] ?? []).contains { hiding.contains($0) }
            }
            await MainActor.run {
                // Bu arada ayar değiştiyse eski sonucu kullanma.
                guard self.sort == sort, self.filter == f, self.effectiveRange == range,
                      self.sources == chosen, self.hidingAlbums == hiding else { return }
                self.apply(all, members: members, hidden: hidden)
            }
        }
    }

    /// Kullanılan tarih aralığı: "son temizlikten beri" ya da seçilen aralık.
    var effectiveRange: ClosedRange<Date>? {
        if sinceCleanup, let d = lastCleanup { return d...Date.distantFuture }
        return dateRange
    }

    /// İçindekiler tekrar gösterilmeyen albümler: kaydırmaya atanmış olanlar.
    /// "Tutulanlar" açıksa hiçbir şey gizlenmez.
    private var hidingAlbums: Set<String> {
        if showKept { return [] }
        return Set(actions.values.compactMap { a -> String? in
            if case .album(let id) = a { return id }
            return nil
        })
    }

    nonisolated private static func assetIds(inAlbums ids: Set<String>) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        var out = Set<String>()
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: Array(ids), options: nil)
            .enumerateObjects { c, _, _ in
                PHAsset.fetchAssets(in: c, options: nil).enumerateObjects { a, _, _ in out.insert(a.localIdentifier) }
            }
        return out
    }

    nonisolated private static func fetchAll(oldestFirst: Bool, range: ClosedRange<Date>?,
                                             albums: Set<String>) -> ([PHAsset], [String: [String]]) {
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
        if albums.isEmpty {
            let r = PHAsset.fetchAssets(with: o)
            var out: [PHAsset] = []
            out.reserveCapacity(r.count)
            r.enumerateObjects { a, _, _ in out.append(a) }
            return (out, [:])
        }
        // Birden çok albümde olan fotoğraf bir kez gösterilir.
        var out: [PHAsset] = []
        var members: [String: [String]] = [:]
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: Array(albums), options: nil)
            .enumerateObjects { c, _, _ in
                PHAsset.fetchAssets(in: c, options: o).enumerateObjects { a, _, _ in
                    if members[a.localIdentifier] == nil { out.append(a) }
                    members[a.localIdentifier, default: []].append(c.localIdentifier)
                }
            }
        if albums.count > 1 {
            let dated = out.map { ($0, $0.creationDate ?? .distantPast) }
            out = dated.sorted { oldestFirst ? $0.1 < $1.1 : $0.1 > $1.1 }.map { $0.0 }
        }
        return (out, members)
    }

    /// Bütün galeride "Fotoğraf" ekran görüntülerini göstermez; albüm seçiliyse içindeki her resim gösterilir.
    nonisolated static func matches(_ a: PHAsset, filter: Int, inAlbums: Bool) -> Bool {
        let shot = a.mediaSubtypes.contains(.photoScreenshot)
        switch filter {
        case 0: return a.mediaType == .image && (inAlbums || !shot)
        case 1: return a.mediaType == .video
        default: return true
        }
    }

    /// Ekran görüntülerinde galerideki "tutulanlar" geçerlidir: daha önce tutulan yeniden sorulmaz.
    private func isSeen(_ id: String, in album: String) -> Bool {
        album == screenshots?.id ? store.kept.contains(id) : store.reviewed(in: album).contains(id)
    }

    private func apply(_ all: [PHAsset], members: [String: [String]], hidden: Set<String>) {
        // Artık var olmayanları çöpten çıkar (yalnızca tam erişimde; sınırlı erişimde görünmeyenler silinmiş sayılmaz).
        // Çöpün kendisi sorgulanır: listede tarih, tür ya da albüm yüzünden görünmeyenler çöpte kalmalı.
        if auth == .authorized && !store.trash.isEmpty {
            var ids = Set<String>()
            PHAsset.fetchAssets(withLocalIdentifiers: store.trash, options: nil)
                .enumerateObjects { a, _, _ in ids.insert(a.localIdentifier) }
            let clean = store.trash.filter { ids.contains($0) }
            if clean.count != store.trash.count { store.setTrash(clean) }
        }
        let trash = Set(store.trash)
        self.members = members
        var seen: Set<String> = []
        if !showKept {
            if sources.isEmpty {
                seen = store.kept
            } else {
                for (id, albums) in members where albums.contains(where: { isSeen(id, in: $0) }) {
                    seen.insert(id)
                }
            }
        }
        let later = store.later
        let open = all.filter {
            Gallery.matches($0, filter: filter, inAlbums: !sources.isEmpty) && !seen.contains($0.localIdentifier)
                && !hidden.contains($0.localIdentifier) && !trash.contains($0.localIdentifier)
        }
        // "Sonra" denilenler en sona.
        queue = open.filter { !later.contains($0.localIdentifier) } + open.filter { later.contains($0.localIdentifier) }
        pos = 0
        trashCount = store.trash.count
        loaded = true
        prefetch()
    }

    // MARK: - Kaydırma ayarları ve albümler

    func action(_ d: SwipeDirection) -> SwipeAction { actions[d] ?? d.defaultAction }

    func setAction(_ d: SwipeDirection, _ a: SwipeAction) {
        guard a != action(d) else { return }
        let before = hidingAlbums
        actions[d] = a
        store.setAction(d, a)
        if hidingAlbums != before { reload() }
    }

    func loadAlbums() {
        guard canRead else { return }
        var out: [Album] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { c, _, _ in
                if c.canPerform(.addContent) {
                    out.append(Album(id: c.localIdentifier, title: c.localizedTitle ?? "Adsız albüm"))
                }
            }
        out.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if out != albums { albums = out }
        let shots = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil)
            .firstObject.map { Album(id: $0.localIdentifier, title: "Ekran görüntüsü") }
        if shots != screenshots { screenshots = shots }
    }

    func name(_ a: SwipeAction) -> String {
        switch a {
        case .trash: return "Sil"
        case .keep: return "Tut"
        case .favorite: return "Favori"
        case .later: return "Sonra"
        case .off: return "Kapalı"
        case .album(let id): return filterAlbums.first { $0.id == id }?.title ?? "Albüm bulunamadı"
        }
    }

    private func collection(_ id: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private func isIn(_ a: PHAsset, album id: String) -> Bool {
        var found = false
        PHAssetCollection.fetchAssetCollectionsContaining(a, with: .album, options: nil)
            .enumerateObjects { c, _, stop in
                if c.localIdentifier == id { found = true; stop.pointee = true }
            }
        return found
    }

    private func add(_ a: PHAsset, to c: PHAssetCollection, decision: UUID) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetCollectionChangeRequest(for: c)?.addAssets([a] as NSArray)
        }) { ok, _ in
            if !ok { Task { @MainActor in self.addFailed(decision) } }
        }
    }

    /// Albüme eklenemeyen fotoğraf tutulmuş sayılmaz, sıraya geri döner.
    private func addFailed(_ decision: UUID) {
        guard let i = history.firstIndex(where: { $0.id == decision }) else { return }
        let d = history.remove(at: i)
        revert(d)
        // Ön karta dokunma: o sırada kaydırılıyor olabilir.
        queue.insert(d.asset, at: min(pos + 1, queue.count))
        prefetch()
        show("Albüme eklenemedi")
    }

    private func remove(_ a: PHAsset, from c: PHAssetCollection) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetCollectionChangeRequest(for: c)?.removeAssets([a] as NSArray)
        }) { ok, _ in
            if !ok { Task { @MainActor in self.show("Albümden çıkarılamadı") } }
        }
    }

    // MARK: - Kararlar

    func decide(_ kind: SwipeAction) {
        guard let a = current else { return }
        let id = a.localIdentifier
        let wasLater = store.later.contains(id)
        let wasKept = store.kept.contains(id)
        let inSources = members[id] ?? []
        let decision = UUID()
        var wasInAlbum = false
        switch kind {
        case .off: return
        case .album(let albumId):
            guard let c = collection(albumId) else {
                loadAlbums()
                show("Albüm bulunamadı. Ayarlar'dan yeniden seç")
                return
            }
            wasInAlbum = isIn(a, album: albumId)
            store.keep(id)
            if !wasInAlbum { add(a, to: c, decision: decision) }
        case .trash: store.toTrash(id)
        case .keep: store.keep(id)
        case .favorite:
            store.keep(id)
            if !a.isFavorite { setFavorite(a, true) }
        case .later:
            store.setLater(id, true)
            queue.append(a)
        }
        history.append(Decision(id: decision, asset: a, kind: kind, wasFavorite: a.isFavorite,
                                wasLater: wasLater, wasInAlbum: wasInAlbum, wasKept: wasKept, inSources: inSources))
        if kind != .trash && kind != .later { inSources.forEach { store.setReviewed(id, in: $0, true) } }
        pos += 1
        trashCount = store.trash.count
        prefetch()
        if kind == .favorite { show("★ Favorilere eklendi") }
        if kind == .later { show("Sona alındı") }
        if case .album = kind { show("\(name(kind)) albümüne eklendi") }
    }

    func undo() {
        guard let d = history.popLast() else { return }
        let id = d.asset.localIdentifier
        if d.kind == .favorite && !d.wasFavorite { setFavorite(d.asset, false) }
        if case .album(let albumId) = d.kind, !d.wasInAlbum, let c = collection(albumId) {
            remove(d.asset, from: c)
        }
        if d.kind == .later, let i = queue.lastIndex(where: { $0.localIdentifier == id }), i >= pos {
            queue.remove(at: i)
        }
        revert(d)
        queue.insert(d.asset, at: pos)
        trashCount = store.trash.count
        prefetch()
        show("Geri alındı")
    }

    /// Kararın kayıtlarını karardan önceki haline döndürür.
    private func revert(_ d: Decision) {
        let id = d.asset.localIdentifier
        store.forget(id)
        if d.wasKept { store.keep(id) }
        store.setLater(id, d.wasLater)
        d.inSources.forEach { store.setReviewed(id, in: $0, false) }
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

    /// Temizlenecek albümleri seçer. Boş: bütün galeri.
    func setSources(_ ids: Set<String>) {
        guard ids != sources else { return }
        sources = ids
        store.sources = ids
        // Ekran görüntüsü video olamaz: yalnızca o seçildiyse Fotoğraf'a geç.
        if let shots = screenshots?.id, ids == [shots], filter == 1 {
            filter = 0
            store.filter = 0
        }
        reload()
    }

    /// Galeriden silinmiş albümleri seçimden çıkarır.
    private func dropMissingSources() {
        guard !sources.isEmpty else { return }
        var found = Set<String>()
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: Array(sources), options: nil)
            .enumerateObjects { c, _, _ in found.insert(c.localIdentifier) }
        guard found != sources else { return }
        sources = found
        store.sources = found
        if found.isEmpty { show("Albüm bulunamadı, bütün galeri açıldı") }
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
        if sources.isEmpty {
            store.clearKept()
        } else {
            sources.forEach { store.clearReviewed(in: $0) }
            if let shots = screenshots?.id {
                store.unkeep(Set(members.filter { $0.value.contains(shots) }.keys))
            }
        }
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
    let id: UUID
    let asset: PHAsset
    let kind: SwipeAction
    let wasFavorite: Bool
    let wasLater: Bool
    let wasInAlbum: Bool
    let wasKept: Bool
    /// Karar albüm temizlenirken verildiyse, öğenin bulunduğu seçili albümler.
    let inSources: [String]
}
