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

    /// 0 = Fotoğraf, 1 = Video, 2 = Hepsi
    var filter: Int {
        get { defaults.integer(forKey: "filter") }
        set { defaults.set(newValue, forKey: "filter") }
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
