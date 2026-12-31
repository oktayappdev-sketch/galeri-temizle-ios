import AVFoundation
import Photos
import SwiftUI

struct ContentView: View {
    @StateObject private var g = Gallery()
    @Environment(\.scenePhase) private var phase

    @State private var drag: CGSize = .zero
    @State private var flying = false
    @State private var cardSize = CGSize(width: 320, height: 520)
    @State private var showTrash = false
    @State private var showRange = false
    @State private var showStats = false
    @State private var showSettings = false
    /// Gizlilik: açılışta fotoğraf yerine "Başla" kartı.
    @State private var started = false

    // Ön karttaki video
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var ended = false
    @State private var loadingVideo = false

    /// Üstteki düğmeler: (filtre no, ad). Ekran görüntüleri Albüm listesinde seçilir.
    private let filters: [(Int, String)] = [(0, "Fotoğraf"), (1, "Video"), (2, "Hepsi")]

    var body: some View {
        ZStack(alignment: .bottom) {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header.padding(.bottom, 10)

                if !g.canRead {
                    permissionView
                } else if !g.loaded {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if g.current == nil {
                    emptyView
                } else if !started {
                    startCard
                } else {
                    cardStack
                    infoLine
                }

                if g.canRead && g.loaded && (started || g.current == nil) {
                    bottomBar.padding(.top, 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if let t = g.toast {
                Text(t)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.85), in: Capsule())
                    .padding(.bottom, 70)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: g.toast)
        .foregroundColor(.white)
        .sheet(isPresented: $showStats) { StatsSheet(g: g) }
        .sheet(isPresented: $showSettings) { SettingsSheet(g: g) }
        .sheet(isPresented: $showRange) {
            RangeSheet(range: g.dateRange) { from, to in
                stopVideo()
                g.setDateRange(from: from, to: to)
            }
        }
        .sheet(isPresented: $showTrash, onDismiss: { g.trashChanged() }) {
            TrashView(g: g)
        }
        .onAppear { if g.canRead { g.reload() } }
        .onChange(of: phase) { p in
            if p == .active {
                g.refreshAuth()
                if g.canRead && !flying { g.reload() }
            } else {
                stopVideo()
                if p == .background { started = false }
            }
        }
        .onChange(of: g.current?.localIdentifier) { _ in stopVideo() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { n in
            if let item = n.object as? AVPlayerItem, item === player?.currentItem {
                playing = false
                ended = true
            }
        }
    }

    // MARK: - Üst kısım

    /// Tek satır: süzgeçler ve simgeler. Altında küçük "kaç kaldı · sıra" menüsü.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                if g.canRead {
                    ForEach(filters, id: \.0) { f in
                        Button {
                            guard !flying, g.filter != f.0 else { return }
                            stopVideo()
                            g.setFilter(f.0)
                        } label: { tab(f.1, on: g.filter == f.0).fixedSize() }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(g.filter == f.0 ? .isSelected : [])
                    }
                    albumMenu
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Button { stopVideo(); showSettings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ayarlar")
                    Button { stopVideo(); showTrash = true } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 40)
                            .overlay(alignment: .topTrailing) {
                                if g.trashCount > 0 {
                                    Text("\(g.trashCount)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Palette.red, in: Capsule())
                                        .offset(x: 2, y: 2)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            if g.canRead { orderMenu }
        }
    }

    /// Birden fazla albüm işaretlenebilir; işaretledikçe açık kalır.
    private var albumMenu: some View {
        Menu {
            Toggle("Bütün galeri", isOn: Binding(
                get: { g.sources.isEmpty },
                set: { _ in pickAlbums([]) }
            ))
            Divider()
            if !g.filterAlbums.isEmpty {
                let all = Set(g.filterAlbums.map { $0.id })
                Toggle("Hepsi", isOn: Binding(
                    get: { g.sources == all },
                    set: { on in pickAlbums(on ? all : []) }
                ))
            }
            ForEach(g.filterAlbums) { a in
                Toggle(a.title, isOn: Binding(
                    get: { g.sources.contains(a.id) },
                    set: { on in pickAlbums(on ? g.sources.union([a.id]) : g.sources.subtracting([a.id])) }
                ))
            }
        } label: {
            tab(albumText, on: !g.sources.isEmpty, arrow: true)
        }
        .staysOpen()
        .accessibilityIdentifier("albumMenu")
    }

    private func pickAlbums(_ ids: Set<String>) {
        guard !flying else { return }
        stopVideo()
        g.setSources(ids)
    }

    private var albumText: String {
        guard let first = g.sources.first else { return "Albüm" }
        return g.sources.count == 1 ? g.name(.album(first)) : "\(g.sources.count) albüm"
    }

    private func tab(_ text: String, on: Bool, arrow: Bool = false) -> some View {
        HStack(spacing: 3) {
            Text(text)
                .font(.system(size: 16, weight: on ? .bold : .medium))
                .lineLimit(1)
            if arrow { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
        }
        .foregroundColor(on ? .white : Palette.muted)
        .frame(height: 40)
        .contentShape(Rectangle())
    }

    private var orderMenu: some View {
        Menu {
            Picker("Sıra", selection: Binding(
                get: { g.sort },
                set: { v in guard !flying else { return }; stopVideo(); g.setSort(v) }
            )) {
                Text("En yeni").tag(0)
                Text("En eski").tag(1)
                Text("En büyük").tag(2)
            }
            Picker("Tarih", selection: Binding(
                get: { g.sinceCleanup ? 2 : g.dateRange == nil ? 0 : 1 },
                set: { v in
                    guard !flying else { return }
                    stopVideo()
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
            Divider()
            Toggle("Tutulanlar", isOn: Binding(
                get: { g.showKept },
                set: { v in guard !flying else { return }; stopVideo(); g.setShowKept(v) }
            ))
        } label: {
            HStack(spacing: 4) {
                Text(orderText).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.footnote)
            .foregroundColor(Palette.muted)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("orderMenu")
    }

    private var orderText: String {
        var parts: [String] = [["En yeni", "En eski", "En büyük"][min(max(g.sort, 0), 2)]]
        if g.loaded { parts.insert("\(g.remaining) kaldı", at: 0) }
        if g.sinceCleanup { parts.append("son temizlikten beri") } else if let r = rangeText { parts.append(r) }
        return parts.joined(separator: " · ")
    }

    private var rangeText: String? {
        guard let r = g.dateRange else { return nil }
        let f = Date.FormatStyle().day().month(.abbreviated).year()
        let a = r.lowerBound.formatted(f), b = r.upperBound.formatted(f)
        return a == b ? a : "\(a) – \(b)"
    }

    // MARK: - Kartlar

    private var cardStack: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let size = geo.size
            ZStack {
                if let n = g.next {
                    media(n)
                        .scaleEffect(0.95)
                        .opacity(0.6)
                }
                if let c = g.current {
                    frontCard(c, size: size)
                }
            }
            .frame(width: w, height: geo.size.height)
            .onAppear { cardSize = size }
            .onChange(of: size) { cardSize = $0 }
        }
    }

    private func media(_ a: PHAsset) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20).fill(Palette.card)
            if let img = g.images[a.localIdentifier] {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
            } else if g.cloudOnly.contains(a.localIdentifier) {
                Text("Bu öğe yalnızca iCloud'da.\nUygulama internet kullanmadığı için gösterilemiyor.")
                    .multilineTextAlignment(.center)
                    .foregroundColor(Palette.muted)
                    .padding(24)
            } else {
                ProgressView()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func frontCard(_ c: PHAsset, size: CGSize) -> some View {
        let isVideo = c.mediaType == .video
        let w = size.width, h = size.height
        let vertical = abs(drag.height) > abs(drag.width)
        let fx = vertical ? 0 : min(1, abs(drag.width) / (w * 0.3))
        let fy = vertical ? min(1, abs(drag.height) / (h * 0.2)) : 0
        return ZStack {
            media(c)
            if let p = player {
                PlayerView(player: p)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
            }
            if isVideo && !playing {
                Group {
                    if loadingVideo {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 34))
                            .offset(x: 3)
                    }
                }
                .foregroundColor(.white)
                .frame(width: 80, height: 80)
                .background(.black.opacity(0.6), in: Circle())
            }
            if isVideo && c.duration > 0 {
                Text(formatDuration(c.duration))
                    .font(.system(size: 14, weight: .bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(14)
            }
            swipeStamp(.right, angle: -15)
                .opacity(drag.width > 0 ? fx : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(24)
            swipeStamp(.left, angle: 15)
                .opacity(drag.width < 0 ? fx : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(24)
            swipeStamp(.up, angle: 0)
                .opacity(drag.height < 0 ? fy : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(40)
            swipeStamp(.down, angle: 0)
                .opacity(drag.height > 0 ? fy : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(40)
        }
        .contentShape(Rectangle())
        .offset(drag)
        .rotationEffect(.degrees(vertical ? 0 : Double(drag.width / max(w, 1) * 15)))
        .onTapGesture { tapCard(c) }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { v in
                    if !flying { drag = v.translation }
                }
                .onEnded { v in
                    guard !flying else { return }
                    let dx = v.translation.width, dy = v.translation.height
                    let px = v.predictedEndTranslation.width, py = v.predictedEndTranslation.height
                    if abs(dy) > abs(dx) {
                        if dy < -h * 0.2 || (py < -h * 0.6 && dy < -h * 0.06) {
                            fly(.up)
                        } else if dy > h * 0.2 || (py > h * 0.6 && dy > h * 0.06) {
                            fly(.down)
                        } else {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { drag = .zero }
                        }
                    } else if dx > w * 0.3 || (px > w * 0.8 && dx > w * 0.08) {
                        fly(.right)
                    } else if dx < -w * 0.3 || (px < -w * 0.8 && dx < -w * 0.08) {
                        fly(.left)
                    } else {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { drag = .zero }
                    }
                }
        )
    }

    /// Fotoğrafın altında küçük tarih · boyut satırı.
    private var infoLine: some View {
        var parts: [String] = []
        if let d = g.current?.creationDate {
            parts.append(d.formatted(Date.FormatStyle().day().month(.wide).year()))
        }
        if let b = g.currentBytes { parts.append(formatBytes(b)) }
        return Text(parts.isEmpty ? " " : parts.joined(separator: " · "))
            .font(.caption)
            .foregroundColor(Palette.muted)
            .padding(.top, 8)
    }

    /// Açılış kartı: fotoğraf göstermeden başlar.
    private var startCard: some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { started = true } } label: {
            VStack(spacing: 10) {
                Text("Başla").font(.system(size: 28, weight: .bold))
                Text("\(g.remaining) \(["fotoğraf", "video", "öğe"][g.filter]) seni bekliyor")
                    .font(.subheadline)
                    .foregroundColor(Palette.muted)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func swipeStamp(_ d: SwipeDirection, angle: Double) -> some View {
        let a = g.action(d)
        let up = g.name(a).uppercased(with: Locale(identifier: "tr_TR"))
        switch a {
        case .trash: stamp(up, Palette.red, angle: angle)
        case .keep: stamp(up, Palette.green, angle: angle)
        case .favorite: stamp("★ " + up, Palette.yellow, angle: angle)
        case .later: stamp(up, Palette.muted, angle: angle)
        case .album: stamp("+ " + g.name(a), Palette.blue, angle: angle)
        case .off: EmptyView()
        }
    }

    private func stamp(_ text: String, _ color: Color, angle: Double) -> some View {
        Text(text)
            .font(.system(size: 30, weight: .heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundColor(color)
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(color, lineWidth: 4))
            .rotationEffect(.degrees(angle))
    }

    /// İnce alt çubuk: solda sayaç, sağda geri al.
    private var bottomBar: some View {
        HStack {
            Button { stopVideo(); showStats = true } label: {
                Text(statsText)
                    .font(.footnote)
                    .lineLimit(1)
                    .foregroundColor(Palette.muted)
                    .frame(maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(Palette.grey, in: Circle())
            }
            .buttonStyle(.plain)
            .opacity(g.history.isEmpty ? 0.3 : 1)
            .disabled(g.history.isEmpty)
            .accessibilityLabel("Geri al")
        }
        .frame(height: 48)
    }

    private var statsText: String {
        if g.deletedCount == 0 {
            return SwipeDirection.allCases.filter { g.action($0) != .off }
                .map { "\($0.arrow) \(g.name(g.action($0)))" }.joined(separator: " · ")
        }
        return "\(g.deletedCount) silindi · \(formatBytes(g.freedBytes)) açıldı  ›"
    }

    // MARK: - Boş / izin ekranları

    private var emptyView: some View {
        VStack(spacing: 14) {
            Spacer()
            Text(emptyText)
                .font(.system(size: 19))
                .multilineTextAlignment(.center)
            PillButton(title: "Çöp kutusunu aç", color: Palette.red) { showTrash = true }
                .frame(maxWidth: 260)
                .padding(.top, 8)
            PillButton(title: "Tuttuklarımı yeniden göster", color: Palette.grey) { g.showKeptAgain() }
                .frame(maxWidth: 260)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyText: String {
        let what = ["fotoğraf", "video", "fotoğraf veya video"][g.filter]
        if g.queue.isEmpty && g.history.isEmpty { return "Bakılacak \(what) yok." }
        return "Bitti! Hepsine baktın.\nSilmek istediklerin çöp kutusunda."
    }

    private var permissionView: some View {
        VStack(spacing: 20) {
            Spacer()
            if g.auth == .notDetermined {
                Text("Fotoğraf ve videolarını gösterebilmem için galeri iznine ihtiyacım var.")
                    .font(.system(size: 18))
                    .multilineTextAlignment(.center)
                PillButton(title: "İzin ver", color: Palette.green) { g.requestAccess() }
                    .frame(maxWidth: 220)
            } else {
                Text("Galeri izni kapalı.\nAyarlar > Galeri Temizle > Fotoğraflar > Tam Erişim'i seç.")
                    .font(.system(size: 18))
                    .multilineTextAlignment(.center)
                PillButton(title: "Ayarları aç", color: Palette.green) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .frame(maxWidth: 220)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Eylemler

    private func fly(_ d: SwipeDirection) {
        guard !flying, g.current != nil else { return }
        let kind = g.action(d)
        guard kind != .off else {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { drag = .zero }
            return
        }
        flying = true
        stopVideo()
        let target: CGSize
        switch d {
        case .left: target = CGSize(width: -cardSize.width * 1.4, height: 0)
        case .right: target = CGSize(width: cardSize.width * 1.4, height: 0)
        case .up: target = CGSize(width: 0, height: -cardSize.height * 1.3)
        case .down: target = CGSize(width: 0, height: cardSize.height * 1.3)
        }
        withAnimation(.easeIn(duration: 0.2)) { drag = target }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                g.decide(kind)
                drag = .zero
            }
            flying = false
        }
    }

    private func undo() {
        guard !flying, !g.history.isEmpty else { return }
        stopVideo()
        g.undo()
    }

    private func tapCard(_ c: PHAsset) {
        guard c.mediaType == .video, !flying, !loadingVideo else { return }
        if let p = player {
            if playing {
                p.pause()
                playing = false
            } else {
                if ended {
                    p.seek(to: .zero)
                    ended = false
                }
                p.play()
                playing = true
            }
            return
        }
        loadingVideo = true
        let o = PHVideoRequestOptions()
        o.isNetworkAccessAllowed = false
        o.deliveryMode = .automatic
        let id = c.localIdentifier
        PHImageManager.default().requestPlayerItem(forVideo: c, options: o) { item, _ in
            Task { @MainActor in
                guard g.current?.localIdentifier == id else { return }
                loadingVideo = false
                guard let item else {
                    g.show("Video oynatılamadı")
                    return
                }
                let p = AVPlayer(playerItem: item)
                player = p
                ended = false
                p.play()
                playing = true
            }
        }
    }

    private func stopVideo() {
        player?.pause()
        player = nil
        playing = false
        ended = false
        loadingVideo = false
    }
}

/// Tarih aralığı seçme penceresi: iki tarih, Uygula ve Tüm tarihler.
struct RangeSheet: View {
    var onApply: (Date?, Date?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var from: Date
    @State private var to: Date

    init(range: ClosedRange<Date>?, onApply: @escaping (Date?, Date?) -> Void) {
        self.onApply = onApply
        let now = Date()
        _from = State(initialValue: range?.lowerBound
                      ?? Calendar.current.date(byAdding: .month, value: -1, to: now) ?? now)
        _to = State(initialValue: range?.upperBound ?? now)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text("Tarih aralığı").font(.system(size: 20, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
            DatePicker("Başlangıç", selection: $from, in: ...Date(), displayedComponents: .date)
            DatePicker("Bitiş", selection: $to, in: from...max(from, Date()), displayedComponents: .date)
            Spacer(minLength: 0)
            PillButton(title: "Uygula", color: Palette.green) {
                onApply(from, to)
                dismiss()
            }
            Button("Tüm tarihler") {
                onApply(nil, nil)
                dismiss()
            }
            .foregroundColor(Palette.muted)
        }
        .padding(20)
        .foregroundColor(.white)
        .environment(\.locale, Locale(identifier: "tr_TR"))
        .background(Palette.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.height(300)])
    }
}

/// Sade bilgi sayfası: toplam kazanç, telefon hafızası, bu oturum, son temizlik.
struct StatsSheet: View {
    @ObservedObject var g: Gallery
    @State private var free: Int64 = 0
    @State private var total: Int64 = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("İstatistik").font(.system(size: 22, weight: .bold))

            VStack(alignment: .leading, spacing: 4) {
                Text(formatBytes(g.freedBytes)).font(.system(size: 40, weight: .bold))
                Text("toplam açılan yer · \(g.deletedCount) silindi")
                    .font(.subheadline).foregroundColor(Palette.muted)
            }

            if total > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.grey)
                            Capsule().fill(Color.white)
                                .frame(width: geo.size.width * CGFloat(max(0, min(1, Double(total - free) / Double(total)))))
                        }
                    }
                    .frame(height: 8)
                    Text("Telefon hafızası: \(formatBytes(free)) boş, toplam \(formatBytes(total))")
                        .font(.subheadline).foregroundColor(Palette.muted)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Bu oturum").font(.headline)
                row("Bakılan", "\(g.history.count)")
                row("Çöpe atılan", "\(count(.trash))")
                row("Tutulan", "\(count(.keep))")
                row("Favori", "\(count(.favorite))")
                if albumCount > 0 { row("Albüme eklenen", "\(albumCount)") }
                row("Açılan yer", formatBytes(g.sessionFreed))
            }

            row("Son temizlik", lastText)

            Spacer(minLength: 0)
        }
        .padding(24)
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .onAppear(perform: readStorage)
    }

    private func count(_ k: SwipeAction) -> Int { g.history.filter { $0.kind == k }.count }

    private var albumCount: Int {
        g.history.filter { if case .album = $0.kind { return true } else { return false } }.count
    }

    private var lastText: String {
        guard let d = g.lastCleanup else { return "henüz yok" }
        if Calendar.current.isDateInToday(d) { return "bugün" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundColor(Palette.muted)
            Spacer()
            Text(v).fontWeight(.semibold)
        }
        .font(.body)
    }

    private func readStorage() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        if let v = try? url.resourceValues(forKeys: keys) {
            free = v.volumeAvailableCapacityForImportantUsage ?? 0
            total = Int64(v.volumeTotalCapacity ?? 0)
        }
    }
}

private extension View {
    /// Menü seçim yapınca kapanmasın (iOS 16.4 ve sonrası).
    @ViewBuilder
    func staysOpen() -> some View {
        if #available(iOS 16.4, *) {
            menuActionDismissBehavior(.disabled)
        } else {
            self
        }
    }
}
