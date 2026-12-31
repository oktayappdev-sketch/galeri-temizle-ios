import SwiftUI

enum SwipeDirection: String, CaseIterable {
    case left, right, up, down

    var title: String {
        switch self {
        case .left: return "Sola"
        case .right: return "Sağa"
        case .up: return "Yukarı"
        case .down: return "Aşağı"
        }
    }

    var arrow: String {
        switch self {
        case .left: return "←"
        case .right: return "→"
        case .up: return "↑"
        case .down: return "↓"
        }
    }

    var icon: String {
        switch self {
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        case .up: return "arrow.up"
        case .down: return "arrow.down"
        }
    }

    var defaultAction: SwipeAction {
        switch self {
        case .left: return .trash
        case .right: return .keep
        case .up: return .favorite
        case .down: return .later
        }
    }
}

/// Bir yöne atanabilen işlem. Albüm, telefondaki kimliğiyle saklanır (adı değişse de bulunur).
enum SwipeAction: Hashable {
    case trash, keep, favorite, later, off
    case album(String)

    static let basic: [SwipeAction] = [.trash, .keep, .favorite, .later, .off]

    init?(code: String) {
        switch code {
        case "trash": self = .trash
        case "keep": self = .keep
        case "favorite": self = .favorite
        case "later": self = .later
        case "off": self = .off
        default:
            guard code.hasPrefix("album:") else { return nil }
            self = .album(String(code.dropFirst(6)))
        }
    }

    var code: String {
        switch self {
        case .trash: return "trash"
        case .keep: return "keep"
        case .favorite: return "favorite"
        case .later: return "later"
        case .off: return "off"
        case .album(let id): return "album:" + id
        }
    }
}

struct Album: Identifiable, Equatable {
    let id: String
    let title: String
}

/// Ayarlar: her kaydırma yönü için bir işlem ya da albüm seçilir.
struct SettingsSheet: View {
    @ObservedObject var g: Gallery
    @Environment(\.dismiss) private var dismiss
    @State private var showRange = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(SwipeDirection.allCases, id: \.self) { d in row(d) }
                } header: {
                    Text("Kaydırınca")
                } footer: {
                    Text(note)
                }
                Section("Liste") {
                    Picker("Sıra", selection: Binding(get: { g.sort }, set: { g.setSort($0) })) {
                        Text("En yeni").tag(0)
                        Text("En eski").tag(1)
                        Text("En büyük").tag(2)
                    }
                    Picker("Tarih", selection: Binding(
                        get: { g.sinceCleanup ? 2 : g.dateRange == nil ? 0 : 1 },
                        set: { v in
                            switch v {
                            case 0: g.setDateRange(from: nil, to: nil); g.setSinceCleanup(false)
                            case 2: g.setSinceCleanup(true)
                            default: showRange = true
                            }
                        }
                    )) {
                        Text("Tüm tarihler").tag(0)
                        if g.lastCleanup != nil { Text("Son temizlikten beri").tag(2) }
                        Text(rangeText ?? "Tarih seç…").tag(1)
                    }
                    if g.dateRange != nil {
                        Button("Tarihi değiştir…") { showRange = true }
                    }
                    Toggle("Tutulanları da göster", isOn: Binding(get: { g.showKept }, set: { g.setShowKept($0) }))
                }
            }
            .navigationTitle("Ayarlar")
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
        .sheet(isPresented: $showRange) {
            RangeSheet(range: g.dateRange) { g.setDateRange(from: $0, to: $1) }
        }
        .onAppear { g.loadAlbums() }
    }

    private var rangeText: String? {
        guard let r = g.dateRange else { return nil }
        let f = Date.FormatStyle().day().month(.abbreviated).year()
        let a = r.lowerBound.formatted(f), b = r.upperBound.formatted(f)
        return a == b ? a : "\(a) – \(b)"
    }

    private func row(_ d: SwipeDirection) -> some View {
        Picker(selection: Binding(
            get: { g.action(d) },
            set: { g.setAction(d, $0) }
        )) {
            Section {
                ForEach(SwipeAction.basic, id: \.self) { a in Text(g.name(a)).tag(a) }
            }
            Section("Albüme ekle") {
                ForEach(g.albums) { a in Text(a.title).tag(SwipeAction.album(a.id)) }
                // Seçili albüm silinmişse seçim boş görünmesin.
                if case .album(let id) = g.action(d), !g.albums.contains(where: { $0.id == id }) {
                    Text(g.name(g.action(d))).tag(g.action(d))
                }
            }
        } label: {
            Label(d.title, systemImage: d.icon)
        }
        .pickerStyle(.menu)
    }

    private var note: String {
        if g.auth == .limited {
            return "Albüm seçebilmek için iPhone ayarlarından Fotoğraflar iznini Tam Erişim yap."
        }
        if g.albums.isEmpty {
            return "Albüm seçmek için önce Fotoğraflar uygulamasında bir albüm aç. Açtığın albüm burada listelenir."
        }
        return "Buraya atadığın albümdeki fotoğraflar tekrar karşına çıkmaz. Galeride durmaya devam ederler."
    }
}
