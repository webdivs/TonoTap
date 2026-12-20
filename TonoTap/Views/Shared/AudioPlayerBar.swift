import AVFoundation
import SwiftUI

/// Plays one local audio file; drives the player bar in History.
@MainActor
final class AudioPlaybackModel: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var loadError: String?

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private(set) var url: URL?

    func load(_ url: URL?) {
        guard url != self.url else { return }
        stop()
        self.url = url
        player = nil
        loadError = nil
        duration = 0
        currentTime = 0
        guard let url else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.prepareToPlay()
            self.player = player
            duration = player.duration
        } catch {
            loadError = error.localizedDescription
        }
    }

    func togglePlay() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            timer?.invalidate()
        } else {
            if player.currentTime >= player.duration - 0.05 { player.currentTime = 0 }
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func seek(to time: TimeInterval) {
        player?.currentTime = time
        currentTime = time
    }

    func stop() {
        player?.stop()
        timer?.invalidate()
        timer = nil
        isPlaying = false
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
                if !player.isPlaying {
                    self.isPlaying = false
                    self.timer?.invalidate()
                }
            }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Play/pause + scrubber + time for a history recording.
struct AudioPlayerBar: View {
    @ObservedObject var model: AudioPlaybackModel

    var body: some View {
        HStack(spacing: 12) {
            Button(action: model.togglePlay) {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(AppColors.brand, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isPlaying ? L10n.t("Pause", "إيقاف مؤقت") : L10n.t("Play", "تشغيل"))
            .disabled(model.duration == 0)

            Slider(
                value: Binding(get: { model.currentTime }, set: { model.seek(to: $0) }),
                in: 0...max(model.duration, 0.1)
            )
            .controlSize(.small)
            .accessibilityLabel(L10n.t("Playback position", "موضع التشغيل"))

            Text("\(AudioPlaybackModel.format(model.currentTime)) / \(AudioPlaybackModel.format(model.duration))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .environment(\.layoutDirection, .leftToRight)  // media controls stay left-to-right
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07)))
    }
}

enum TextDirection {
    /// True when the first letter with a strong direction is Arabic/Hebrew.
    static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: return false
            default: continue
            }
        }
        return false
    }
}
