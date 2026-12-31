import SwiftUI

/// Bütün süzgeçler tek küçük panelde: tür, albüm, sıra, tarih. Dokundukça uygulanır, panel açık kalır.
struct FilterPanel: View {
    @ObservedObject var g: Gallery
    /// Her değişiklikten önce çağrılır (oynayan videoyu durdurur). false dönerse değişiklik yapılmaz.
    var willChange: () -> Bool
    var onPickDates: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowLayout {
                chip("Foto", g.filter == 0, "Fotoğraf") { g.setFilter(0) }
                chip("Video", g.filter == 1) { g.setFilter(1) }
                chip("Hepsi", g.filter == 2) { g.setFilter(2) }
            }
            if !g.filterAlbums.isEmpty {
                Divider()
                ViewThatFits(in: .vertical) {
                    albums
                    ScrollView { albums }
                }
                .frame(maxHeight: 230)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            FlowLayout {
                chip("Yeni", g.sort == 0, "En yeni önce") { g.setSort(0) }
                chip("Eski", g.sort == 1, "En eski önce") { g.setSort(1) }
                chip("Büyük", g.sort == 2, "En büyük önce") { g.setSort(2) }
            }
            Divider()
            FlowLayout {
                chip(rangeText ?? "Tarih", g.dateRange != nil) { onPickDates() }
                if g.lastCleanup != nil {
                    chip("Son temizlik", g.sinceCleanup, "Son temizlikten beri") { g.setSinceCleanup(!g.sinceCleanup) }
                }
                chip("Tutulan", g.showKept, "Tutulanları da göster") { g.setShowKept(!g.showKept) }
            }
        }
        .padding(12)
        .background(Color(red: 0.12, green: 0.12, blue: 0.14), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.6), radius: 24, y: 8)
        .frame(maxWidth: 300, alignment: .leading)
    }

    private var albums: some View {
        let all = Set(g.filterAlbums.map { $0.id })
        return FlowLayout {
            chip("Tümü", g.sources == all, "Bütün albümler") { g.setSources(g.sources == all ? [] : all) }
            ForEach(g.filterAlbums) { a in
                let on = g.sources.contains(a.id)
                chip(a.id == g.screenshots?.id ? "Ekran" : a.title, on, a.title) {
                    g.setSources(on ? g.sources.subtracting([a.id]) : g.sources.union([a.id]))
                }
            }
        }
    }

    private var rangeText: String? {
        guard let r = g.dateRange else { return nil }
        let f = Date.FormatStyle().day().month(.abbreviated)
        let a = r.lowerBound.formatted(f), b = r.upperBound.formatted(f)
        return a == b ? a : "\(a) – \(b)"
    }

    private func chip(_ text: String, _ on: Bool, _ label: String? = nil, action: @escaping () -> Void) -> some View {
        Button { if willChange() { action() } } label: {
            Text(text)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .lineLimit(1)
                .foregroundColor(on ? .black : .white)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(on ? Color.white : Palette.grey, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? text)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Sığmayanı alt satıra geçiren dizilim.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(bounds.width, subviews).frames
        for (v, f) in zip(subviews, frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, used: CGFloat = 0
        for v in subviews {
            var s = v.sizeThatFits(.unspecified)
            s.width = min(s.width, width)
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: s))
            x += s.width + spacing
            row = max(row, s.height)
            used = max(used, x - spacing)
        }
        return (CGSize(width: used, height: y + row), frames)
    }
}
