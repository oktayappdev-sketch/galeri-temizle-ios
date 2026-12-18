import AVFoundation
import Photos
import SwiftUI

struct ContentView: View {
    @StateObject private var g = Gallery()
    @Environment(\.scenePhase) private var phase

    @State private var drag: CGFloat = 0
    @State private var flying = false
    @State private var cardWidth: CGFloat = 320
    @State private var showTrash = false
    @State private var showRange = false

    // Ön karttaki video
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var ended = false
    @State private var loadingVideo = false

    /// Menüde görünen sıra: (filtre no, ad)
    private let filters: [(Int, String)] = [(0, "Fotoğraflar"), (3, "Ekran görüntüleri"), (1, "Videolar"), (2, "Hepsi")]

    var body: some View {
        ZStack(alignment: .bottom) {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                    .padding(.bottom, 12)

                if !g.canRead {
                    permissionView
                } else if !g.loaded {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if g.current == nil {
                    emptyView
                } else {
                    cardStack
                }

                if g.canRead && g.loaded {
                    bottomBar.padding(.top, 12)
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

    private var header: some View {
        HStack(alignment: .center) {
            Menu {
                Picker("Göster", selection: Binding(
                    get: { g.filter },
                    set: { f in guard !flying else { return }; stopVideo(); g.setFilter(f) }
                )) {
                    ForEach(filters, id: \.0) { f in Text(f.1).tag(f.0) }
                }
                Picker("Sıra", selection: Binding(
                    get: { g.newestFirst },
                    set: { v in guard !flying else { return }; stopVideo(); g.setNewestFirst(v) }
                )) {
                    Text("En yeniden başla").tag(true)
                    Text("En eskiden başla").tag(false)
                }
                Picker("Tarih", selection: Binding(
                    get: { g.dateRange == nil ? 0 : 1 },
                    set: { v in
                        guard !flying else { return }
                        if v == 0 { stopVideo(); g.setDateRange(from: nil, to: nil) } else { showRange = true }
                    }
                )) {
                    Text("Tüm tarihler").tag(0)
                    Text(rangeText ?? "Tarih aralığı seç…").tag(1)
                }
                if g.dateRange != nil {
                    Button("Tarih aralığını değiştir…") { showRange = true }
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(filterName).font(.system(size: 20, weight: .bold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Palette.muted)
                    }
                    Text(counterText)
                        .font(.footnote)
                        .foregroundColor(Palette.muted)
                }
                .foregroundColor(.white)
            }
            Spacer()
            Button { stopVideo(); showTrash = true } label: {
                Image(systemName: "trash")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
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

    private var filterName: String {
        filters.first { $0.0 == g.filter }?.1 ?? "Hepsi"
    }

    private var counterText: String {
        guard g.canRead, g.loaded else { return " " }
        return "\(g.remaining) kaldı · " + (rangeText ?? (g.newestFirst ? "en yeni önce" : "en eski önce"))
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
            ZStack {
                if let n = g.next {
                    media(n)
                        .scaleEffect(0.95)
                        .opacity(0.6)
                }
                if let c = g.current {
                    frontCard(c, width: w)
                }
            }
            .frame(width: w, height: geo.size.height)
            .onAppear { cardWidth = w }
            .onChange(of: w) { cardWidth = $0 }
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

    private func frontCard(_ c: PHAsset, width w: CGFloat) -> some View {
        let isVideo = c.mediaType == .video
        let f = min(1, abs(drag) / (w * 0.3))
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
            stamp("TUT", Palette.green, angle: -15)
                .opacity(drag > 0 ? f : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(24)
            stamp("SİL", Palette.red, angle: 15)
                .opacity(drag < 0 ? f : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(24)
        }
        .contentShape(Rectangle())
        .offset(x: drag)
        .rotationEffect(.degrees(Double(drag / max(w, 1) * 15)))
        .onTapGesture { tapCard(c) }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { v in
                    if !flying { drag = v.translation.width }
                }
                .onEnded { v in
                    guard !flying else { return }
                    let dx = v.translation.width
                    let predicted = v.predictedEndTranslation.width
                    if dx > w * 0.3 || (predicted > w * 0.8 && dx > w * 0.08) {
                        fly(1)
                    } else if dx < -w * 0.3 || (predicted < -w * 0.8 && dx < -w * 0.08) {
                        fly(-1)
                    } else {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { drag = 0 }
                    }
                }
        )
    }

    private func stamp(_ text: String, _ color: Color, angle: Double) -> some View {
        Text(text)
            .font(.system(size: 30, weight: .heavy))
            .foregroundColor(color)
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(color, lineWidth: 4))
            .rotationEffect(.degrees(angle))
    }

    /// İnce alt çubuk: solda sayaç, sağda geri al.
    private var bottomBar: some View {
        HStack {
            Text(statsText)
                .font(.footnote)
                .foregroundColor(Palette.muted)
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
        if g.deletedCount == 0 { return "← sil   ·   tut →" }
        return "\(g.deletedCount) silindi · \(formatBytes(g.freedBytes)) açıldı"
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
        let what = ["fotoğraf", "video", "fotoğraf veya video", "ekran görüntüsü"][g.filter]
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

    /// dir < 0: çöpe, dir > 0: tut
    private func fly(_ dir: Int) {
        guard !flying, g.current != nil else { return }
        flying = true
        stopVideo()
        withAnimation(.easeIn(duration: 0.2)) {
            drag = CGFloat(dir) * cardWidth * 1.4
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                g.decide(dir)
                drag = 0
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
