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

    // Ön karttaki video
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var ended = false
    @State private var loadingVideo = false

    private let filterNames = ["Fotoğraf", "Video", "Hepsi"]

    var body: some View {
        ZStack(alignment: .bottom) {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                chips
                Text("← Sola kaydır: sil      Sağa kaydır: tut →")
                    .font(.footnote)
                    .foregroundColor(Palette.muted)
                    .padding(.vertical, 10)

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

                if g.canRead && g.loaded && (g.current != nil || !g.history.isEmpty) {
                    buttons.padding(.top, 16)
                }
            }
            .padding(16)

            if let t = g.toast {
                Text(t)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.85), in: Capsule())
                    .padding(.bottom, 90)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: g.toast)
        .foregroundColor(.white)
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
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Galeri Temizle").font(.system(size: 24, weight: .bold))
                Text(counterText).font(.subheadline).foregroundColor(Palette.muted)
            }
            Spacer()
            Button { stopVideo(); showTrash = true } label: {
                Text("🗑  Çöp (\(g.trashCount))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Palette.grey, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
    }

    private var counterText: String {
        guard g.canRead, g.loaded else { return " " }
        let what = g.filter == 0 ? " fotoğraf" : g.filter == 1 ? " video" : ""
        return "Kalan: \(g.remaining)\(what)"
    }

    private var chips: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { i in
                let on = g.filter == i
                Button {
                    guard !flying else { return }
                    stopVideo()
                    g.setFilter(i)
                } label: {
                    Text(filterNames[i])
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(on ? Palette.bg : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(on ? Color.white : Palette.grey, in: RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 12)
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

    private var buttons: some View {
        HStack(spacing: 12) {
            PillButton(title: "✕  Sil", color: Palette.red) { fly(-1) }
                .opacity(g.current == nil ? 0.4 : 1)
            PillButton(title: "↶  Geri al", color: Palette.grey) { undo() }
                .opacity(g.history.isEmpty ? 0.4 : 1)
            PillButton(title: "✓  Tut", color: Palette.green) { fly(1) }
                .opacity(g.current == nil ? 0.4 : 1)
        }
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
        let what = g.filter == 0 ? "fotoğraf" : g.filter == 1 ? "video" : "fotoğraf veya video"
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
