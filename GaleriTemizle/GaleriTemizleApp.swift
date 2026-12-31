import AVFoundation
import SwiftUI

@main
struct GaleriTemizleApp: App {
    init() {
        // Videolar sessiz modda da sesli oynasın.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}

enum Palette {
    static let bg = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let card = Color(red: 0.13, green: 0.13, blue: 0.15)
    static let grey = Color(red: 0.22, green: 0.22, blue: 0.25)
    static let muted = Color(white: 0.62)
    static let green = Color(red: 0.18, green: 0.70, blue: 0.40)
    static let red = Color(red: 0.90, green: 0.27, blue: 0.27)
    static let blue = Color(red: 0.30, green: 0.60, blue: 0.98)
    static let yellow = Color(red: 0.98, green: 0.78, blue: 0.25)
}

struct PillButton: View {
    let title: String
    let color: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(color, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let s = Int(seconds.rounded())
    let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
}
