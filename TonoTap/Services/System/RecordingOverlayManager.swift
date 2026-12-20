import AppKit
import SwiftUI

/// Manages a floating NSPanel HUD that narrates the dictation lifecycle
/// (recording → transcribing → post-processing → pasted). Never steals
/// keyboard focus.
@MainActor
final class RecordingOverlayManager {

    private var panel: NSPanel?
    private var hostingController: NSHostingController<AnyView>?
    private var viewModel = RecordingOverlayViewModel()
    private var waveformViewModel = RecordingWaveformViewModel()

    private var elapsedTimer: Timer?
    private var recordingStartedAt: Date?
    // MARK: - Public API

    /// Updates the displayed phase, showing the panel if needed.
    /// Recording resets the timer and waveform history.
    func update(phase: OverlayPhase) {
        if phase == .recording, recordingStartedAt == nil {
            recordingStartedAt = Date()
            viewModel.elapsedSeconds = 0
            waveformViewModel.reset()
            startElapsedTimer()
        }
        if phase != .recording {
            stopElapsedTimer()
        }
        viewModel.phase = phase
        show()
    }

    func hide() {
        stopElapsedTimer()
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup(
            { ctx in
                ctx.duration = 0.2
                panel.animator().alphaValue = 0
            },
            completionHandler: { [weak panel] in
                panel?.orderOut(nil)
            })
        waveformViewModel.reset()
        viewModel.isMicMutedWarning = false
        viewModel.livePreview = ""
    }

    func updateAudioLevel(_ level: Float) {
        guard viewModel.phase == .recording else { return }
        waveformViewModel.updateAudioLevel(level)
    }

    func updateMicWarning(_ isWarning: Bool) {
        if viewModel.isMicMutedWarning != isWarning {
            viewModel.isMicMutedWarning = isWarning
        }
    }

    func updateLanguage(_ language: String) {
        viewModel.languageLabel = language
    }

    func updateLivePreview(_ text: String) {
        let preview = String(text.suffix(240))
        if preview != viewModel.livePreview {
            viewModel.livePreview = preview
        }
    }

    // MARK: - Elapsed timer

    private func startElapsedTimer() {
        elapsedTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let start = self.recordingStartedAt else { return }
                self.viewModel.elapsedSeconds = Int(Date().timeIntervalSince(start))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        elapsedTimer = timer
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        recordingStartedAt = nil
    }

    // MARK: - Panel

    private func show() {
        if panel == nil { createPanel() }
        guard let panel else { return }

        // Reposition in case screen geometry changed
        repositionPanel(panel)

        guard !panel.isVisible else { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    /// The fixed panel size. The SwiftUI root is pinned to exactly this so its
    /// reported ideal size never changes: see `createPanel` for why that matters.
    private static let overlaySize = NSSize(width: 440, height: 112)

    private func createPanel() {
        let vm = viewModel
        let waveformVM = waveformViewModel
        // Pin the SwiftUI root to the panel's exact size. The live waveform,
        // timer and phase transitions mutate the view tree continuously; if the
        // root could resize, every mutation pushes a new content-size extremum
        // into AppKit's constraint pass, which re-enters `updateConstraints`
        // and throws inside `_postWindowNeedsUpdateConstraints` (EXC_BREAKPOINT).
        // A constant outer frame makes that path a no-op.
        let view = AnyView(
            RecordingOverlayView(viewModel: vm, waveformViewModel: waveformVM)
                .frame(width: Self.overlaySize.width, height: Self.overlaySize.height)
        )
        // Embed via NSHostingController (Apple's recommended AppKit bridge) with
        // sizing disabled, rather than setting an NSHostingView as the window's
        // contentView. The controller path does not tie the window's content-size
        // constraints to the SwiftUI graph, which is what crashed on macOS 26.
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.overlaySize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.ignoresMouseEvents = true
        newPanel.contentViewController = controller

        repositionPanel(newPanel)
        self.panel = newPanel
        self.hostingController = controller
    }

    private func repositionPanel(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Wider than the old 220pt pill: the recording layout now carries the
        // history waveform + timer + language chip, and transcribing shows
        // provider names. The capsule centers itself inside.
        let overlaySize = Self.overlaySize
        let origin = NSPoint(
            x: screenFrame.midX - overlaySize.width / 2,
            y: screenFrame.minY + 60
        )
        panel.setFrame(NSRect(origin: origin, size: overlaySize), display: false)
    }
}
