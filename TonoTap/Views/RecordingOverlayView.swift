import SwiftUI

// MARK: - Overlay phase

enum OverlayPhase: Equatable, Sendable {
    case recording
    case transcribing(String)
    case postProcessing(String)
    case success(Double)
    /// Short, user-facing reason; the full error is in the Activity Log.
    case failed(String)
}

// MARK: - View models

@MainActor
final class RecordingOverlayViewModel: ObservableObject {
    @Published var phase: OverlayPhase = .recording
    @Published var elapsedSeconds: Int = 0
    @Published var isMicMutedWarning = false
    @Published var languageLabel: String = ""
    @Published var livePreview: String = ""
}

/// Isolates high-frequency microphone updates from the rest of the HUD.
@MainActor
final class RecordingWaveformViewModel: ObservableObject {
    @Published private(set) var audioLevel: Float = 0
    @Published private(set) var levelHistory: [Float] = []

    private var lastHistorySampleAt: TimeInterval = 0
    private static let historySampleInterval: TimeInterval = 0.12
    private static let historyCapacity = 12

    func updateAudioLevel(_ level: Float, at now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        guard level.isFinite else { return }
        let clamped = max(0, min(1, level))
        let smoothed = audioLevel * 0.55 + clamped * 0.45

        if now - lastHistorySampleAt >= Self.historySampleInterval {
            lastHistorySampleAt = now
            levelHistory.append(smoothed)
            if levelHistory.count > Self.historyCapacity {
                levelHistory.removeFirst(levelHistory.count - Self.historyCapacity)
            }
        }

        guard abs(smoothed - audioLevel) > 0.01 else { return }
        audioLevel = smoothed
    }

    func reset() {
        audioLevel = 0
        levelHistory = []
        lastHistorySampleAt = 0
    }
}

enum OverlayTranscriptLayout {
    static func direction(for text: String) -> LayoutDirection {
        for scalar in text.unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(scalar) {
            switch scalar.value {
            case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF,
                0xFB50...0xFDFF, 0xFE70...0xFEFF:
                return .rightToLeft
            default:
                if CharacterSet.letters.contains(scalar) { return .leftToRight }
            }
        }
        return L10n.layoutDirection
    }
}

// MARK: - View

struct RecordingOverlayView: View {
    @ObservedObject var viewModel: RecordingOverlayViewModel
    let waveformViewModel: RecordingWaveformViewModel
    @State private var isPulsing = false
    @State private var shakeOffset: CGFloat = 0

    private var isRecording: Bool { viewModel.phase == .recording }
    private var showsLivePreview: Bool { isRecording && !viewModel.livePreview.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    OverlayPhaseContent(
                        phase: viewModel.phase,
                        isMicMutedWarning: viewModel.isMicMutedWarning,
                        elapsedSeconds: viewModel.elapsedSeconds,
                        waveformViewModel: waveformViewModel,
                        isPulsing: $isPulsing
                    )
                    if showsLivePreview { Spacer(minLength: 4) }
                    if !viewModel.languageLabel.isEmpty, showsLanguageChip {
                        Text(viewModel.languageLabel)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(AppColors.brand)
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(AppColors.brandTint, in: Capsule())
                    }
                }
                .frame(height: 44)
                .padding(.horizontal, 16)

                if showsLivePreview {
                    Divider().opacity(0.5).padding(.horizontal, 12)
                    LiveTranscriptRow(text: viewModel.livePreview)
                        .frame(height: 48)
                }
            }
            .frame(width: showsLivePreview ? 420 : nil)
            .fixedSize(horizontal: !showsLivePreview, vertical: false)
            .appGlass(in: RoundedRectangle(cornerRadius: showsLivePreview ? 20 : 22, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 12, x: 0, y: 6)
            .offset(x: shakeOffset)
            .animation(.smooth(duration: 0.2), value: showsLivePreview)
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: viewModel.phase)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .environment(\.layoutDirection, L10n.layoutDirection)
        .onChange(of: viewModel.isMicMutedWarning) {
            guard viewModel.isMicMutedWarning else { return }
            withAnimation(.linear(duration: 0.06).repeatCount(5, autoreverses: true)) {
                shakeOffset = 5
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                withAnimation(.linear(duration: 0.06)) { shakeOffset = 0 }
            }
        }
    }

    private var showsLanguageChip: Bool {
        switch viewModel.phase {
        case .recording, .transcribing: return !viewModel.isMicMutedWarning
        case .postProcessing, .success, .failed: return false
        }
    }
}

private struct OverlayPhaseContent: View {
    let phase: OverlayPhase
    let isMicMutedWarning: Bool
    let elapsedSeconds: Int
    let waveformViewModel: RecordingWaveformViewModel
    @Binding var isPulsing: Bool

    var body: some View {
        HStack(spacing: 10) { content }
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .recording:
            if isMicMutedWarning {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.orange)
                    .symbolEffect(.bounce, value: isMicMutedWarning)
                Text(L10n.t("No input: is your mic muted?", "لا صوت: هل الميكروفون مكتوم؟"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
            } else {
                pulsingDot
                HistoryWaveformCanvas(viewModel: waveformViewModel)
                Text(timerText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

        case .transcribing(let who):
            ProgressView()
                .controlSize(.small)
            Text(who + "…")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: 230)

        case .postProcessing(let badge):
            Image(systemName: "wand.and.stars")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.brand)
                .symbolEffect(.pulse)
            Text(badge.isEmpty ? L10n.t("Processing…", "يعالج…") : badge + "…")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)

        case .success(let totalSeconds):
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.green)
            Text(L10n.t("Pasted", "تم اللصق"))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
            Text(String(format: "%.1f s", totalSeconds))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)

        case .failed(let reason):
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.red)
            Text(reason)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: 340)
        }
    }

    private var pulsingDot: some View {
        ZStack {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
            Circle()
                .stroke(Color.red.opacity(0.5), lineWidth: 2)
                .frame(width: 8, height: 8)
                .scaleEffect(isPulsing ? 2.6 : 1)
                .opacity(isPulsing ? 0 : 0.9)
                .animation(
                    isPulsing
                        ? .easeOut(duration: 1.0).repeatForever(autoreverses: false)
                        : .default,
                    value: isPulsing
                )
        }
        .task { isPulsing = true }
    }

    private var timerText: String {
        String(format: "%d:%02d", elapsedSeconds / 60, elapsedSeconds % 60)
    }
}

private struct LiveTranscriptRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(.primary)
            .lineLimit(2)
            .truncationMode(.head)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .environment(\.layoutDirection, OverlayTranscriptLayout.direction(for: text))
            .accessibilityLabel(L10n.t("Live transcript: \(text)", "النص المباشر: \(text)"))
    }
}

/// Voice-Memos-style waveform drawn in one Canvas pass. Only this subview
/// observes high-frequency audio state.
private struct HistoryWaveformCanvas: View {
    @ObservedObject var viewModel: RecordingWaveformViewModel

    private static let barCount = 9
    private static let maxH: CGFloat = 20
    private static let minH: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            let barWidth: CGFloat = 3
            let spacing = (size.width - barWidth * CGFloat(Self.barCount)) / CGFloat(Self.barCount - 1)

            for index in 0..<Self.barCount {
                let height = barHeight(index: index)
                let rect = CGRect(
                    x: CGFloat(index) * (barWidth + spacing),
                    y: (size.height - height) / 2,
                    width: barWidth,
                    height: height
                )
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(Color.red.opacity(opacity(index: index)))
                )
            }
        }
        .frame(width: 48, height: Self.maxH)
        .accessibilityHidden(true)
    }

    private func barHeight(index: Int) -> CGFloat {
        let level: Float
        if index == Self.barCount - 1 {
            level = viewModel.audioLevel
        } else {
            let historySlot = viewModel.levelHistory.count - (Self.barCount - 1) + index
            level =
                historySlot >= 0 && historySlot < viewModel.levelHistory.count
                ? viewModel.levelHistory[historySlot]
                : 0
        }
        guard level.isFinite else { return Self.minH }
        return Self.minH + CGFloat(min(max(level, 0), 1)) * (Self.maxH - Self.minH)
    }

    private func opacity(index: Int) -> Double {
        0.45 + 0.55 * Double(index) / Double(Self.barCount - 1)
    }
}
