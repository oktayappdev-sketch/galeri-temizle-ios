import Foundation

/// Kalıcı durum: tutulanlar, çöp kutusu ve seçili filtre. Hepsi telefonda kalır.
final class Store {
    private let defaults = UserDefaults.standard
    private(set) var kept: Set<String>
    private(set) var trash: [String]
    /// "Sonra karar ver" denilenler: sıranın sonuna konur.
    private(set) var later: Set<String>
    private var reviewedCache: [String: Set<String>] = [:]

    init() {
        kept = Set(defaults.stringArray(forKey: "kept") ?? [])
        trash = defaults.stringArray(forKey: "trash") ?? []
        later = Set(defaults.stringArray(forKey: "later") ?? [])
    }

    /// 0 = Fotoğraf, 1 = Video, 2 = Hepsi
    var filter: Int {
        get {
            let f = defaults.integer(forKey: "filter")
            return (0...2).contains(f) ? f : 0   // 3 eskiden ekran görüntüsüydü, artık albüm listesinde
        }
        set { defaults.set(newValue, forKey: "filter") }
    }

    /// 0 = en yeni önce, 1 = en eski önce, 2 = en büyük önce
    var sort: Int {
        get {
            if let v = defaults.object(forKey: "sort") as? Int { return v }
            return (defaults.object(forKey: "newestFirst") as? Bool ?? true) ? 0 : 1
        }
        set { defaults.set(newValue, forKey: "sort") }
    }

    /// true: yalnızca son temizlikten sonra çekilenler
    var sinceCleanup: Bool {
        get { defaults.bool(forKey: "sinceCleanup") }
        set { defaults.set(newValue, forKey: "sinceCleanup") }
    }

    /// true: daha önce tutulanlar da gösterilir
    var showKept: Bool {
        get { defaults.bool(forKey: "showKept") }
        set { defaults.set(newValue, forKey: "showKept") }
    }

    /// Temizlenen albümler. Boş: bütün galeri.
    var sources: Set<String> {
        get {
            if let a = defaults.stringArray(forKey: "sources") { return Set(a) }
            return Set([defaults.string(forKey: "source")].compactMap { $0 })   // 1.3'te tek albüm seçiliyordu
        }
        set { defaults.set(Array(newValue), forKey: "sources") }
    }

    /// Bir albüm temizlenirken bakılıp tutulanlar. Galerideki "tutulanlar"dan ayrıdır:
    /// albüm ilk seçildiğinde içindeki her şey gösterilir.
    func reviewed(in album: String) -> Set<String> {
        if let r = reviewedCache[album] { return r }
        let r = Set(defaults.stringArray(forKey: "reviewed." + album) ?? [])
        reviewedCache[album] = r
        return r
    }

    func setReviewed(_ id: String, in album: String, _ on: Bool) {
        var r = reviewed(in: album)
        if on { r.insert(id) } else { r.remove(id) }
        reviewedCache[album] = r
        defaults.set(Array(r), forKey: "reviewed." + album)
    }

    func clearReviewed(in album: String) {
        reviewedCache[album] = []
        defaults.removeObject(forKey: "reviewed." + album)
    }

    /// Bir kaydırma yönüne atanmış işlem.
    func action(_ d: SwipeDirection) -> SwipeAction {
        defaults.string(forKey: "swipe." + d.rawValue).flatMap { SwipeAction(code: $0) } ?? d.defaultAction
    }

    func setAction(_ d: SwipeDirection, _ a: SwipeAction) {
        defaults.set(a.code, forKey: "swipe." + d.rawValue)
    }

    /// Son kalıcı silme zamanı.
    var lastCleanup: Date? { defaults.object(forKey: "lastCleanup") as? Date }

    /// Seçili tarih aralığı (gün başı / gün sonu dahil). nil: tüm tarihler.
    var dateRange: ClosedRange<Date>? {
        get {
            guard let a = defaults.object(forKey: "rangeFrom") as? Date,
                  let b = defaults.object(forKey: "rangeTo") as? Date, a <= b else { return nil }
            return a...b
        }
        set {
            if let r = newValue {
                defaults.set(r.lowerBound, forKey: "rangeFrom")
                defaults.set(r.upperBound, forKey: "rangeTo")
            } else {
                defaults.removeObject(forKey: "rangeFrom")
                defaults.removeObject(forKey: "rangeTo")
            }
        }
    }

    /// Şimdiye kadar kalıcı olarak silinen öğe sayısı ve açılan yer (bayt).
    var deletedCount: Int { defaults.integer(forKey: "deletedCount") }
    var freedBytes: Int64 { (defaults.object(forKey: "freedBytes") as? NSNumber)?.int64Value ?? 0 }

    func addDeleted(count: Int, bytes: Int64) {
        defaults.set(deletedCount + count, forKey: "deletedCount")
        defaults.set(NSNumber(value: freedBytes + bytes), forKey: "freedBytes")
        defaults.set(Date(), forKey: "lastCleanup")
    }

    func setLater(_ id: String, _ on: Bool) {
        if on { later.insert(id) } else { later.remove(id) }
        defaults.set(Array(later), forKey: "later")
    }

    func keep(_ id: String) {
        if later.contains(id) { setLater(id, false) }
        kept.insert(id)
        saveKept()
    }

    func toTrash(_ id: String) {
        if later.contains(id) { setLater(id, false) }
        if !trash.contains(id) { trash.append(id) }
        saveTrash()
    }

    /// "Tutulanlar"dan çıkarır, yeniden gösterilsinler diye.
    func unkeep(_ ids: Set<String>) {
        kept.subtract(ids)
        saveKept()
    }

    /// Bir kararı unutur (geri alma için).
    func forget(_ id: String) {
        if kept.remove(id) != nil { saveKept() }
        if let i = trash.firstIndex(of: id) {
            trash.remove(at: i)
            saveTrash()
        }
    }

    func setTrash(_ ids: [String]) {
        trash = ids
        saveTrash()
    }

    func clearKept() {
        kept.removeAll()
        saveKept()
    }

    private func saveKept() { defaults.set(Array(kept), forKey: "kept") }
    private func saveTrash() { defaults.set(trash, forKey: "trash") }
}
