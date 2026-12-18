import Foundation

/// Kalıcı durum: tutulanlar, çöp kutusu ve seçili filtre. Hepsi telefonda kalır.
final class Store {
    private let defaults = UserDefaults.standard
    private(set) var kept: Set<String>
    private(set) var trash: [String]

    init() {
        kept = Set(defaults.stringArray(forKey: "kept") ?? [])
        trash = defaults.stringArray(forKey: "trash") ?? []
    }

    /// 0 = Fotoğraf, 1 = Video, 2 = Hepsi, 3 = Ekran görüntüsü
    var filter: Int {
        get { defaults.integer(forKey: "filter") }
        set { defaults.set(newValue, forKey: "filter") }
    }

    /// true: en yeniden başla, false: en eskiden başla
    var newestFirst: Bool {
        get { defaults.object(forKey: "newestFirst") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "newestFirst") }
    }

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
    }

    func keep(_ id: String) {
        kept.insert(id)
        saveKept()
    }

    func toTrash(_ id: String) {
        if !trash.contains(id) { trash.append(id) }
        saveTrash()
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
