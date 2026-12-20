import AppKit
import SwiftUI

/// Floating chooser shown when A/B comparison mode produced two transcripts.
/// Non-activating so the target app keeps focus: clicking a card pastes that
/// transcript into wherever the user was typing.
@MainActor
final class ComparisonWindowManager {
    private var panel: NSPanel?
    private var hostingController: NSHostingController<AnyView>?
    private var timeoutTask: Task<Void, Never>?

    private static let panelSize = NSSize(width: 640, height: 340)

    /// Shows the chooser. `onChoose` receives the picked candidate; `onDismiss`
    /// fires when the user closes without choosing (nothing is pasted).
    func show(
        payload: DictationPipeline.ComparisonPayload,
        onChoose: @escaping (DictationPipeline.ComparisonPayload.Candidate) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        hide()

        let view = ComparisonChooserView(
            payload: payload,
            onChoose: { [weak self] candidate in
                self?.hide()
                onChoose(candidate)
            },
            onDismiss: { [weak self] in
                self?.hide()
                onDismiss()
            }
        )
        // Pin the SwiftUI root to the panel's exact size and embed via an
        // NSHostingController with sizing disabled (Apple's recommended AppKit
        // bridge). Setting an NSHostingView as a borderless panel's contentView
        // ties the window's content-size constraints to the SwiftUI graph and
        // crashes inside `_postWindowNeedsUpdateConstraints` on macOS 26.
        let sized = AnyView(
            view.frame(width: Self.panelSize.width, height: Self.panelSize.height)
        )
        let controller = NSHostingController(rootView: sized)
        controller.sizingOptions = []

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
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
        newPanel.ignoresMouseEvents = false
        newPanel.contentViewController = controller

        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = Self.panelSize
        newPanel.setFrame(
            NSRect(
                x: screenFrame.midX - size.width / 2,
                y: screenFrame.minY + 110,
                width: size.width, height: size.height
            ), display: false)

        newPanel.alphaValue = 0
        newPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            newPanel.animator().alphaValue = 1
        }
        panel = newPanel
        hostingController = controller

        // Auto-dismiss after 45s so a forgotten chooser doesn't float forever.
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled else { return }
            self?.hide()
            onDismiss()
        }
    }

    func hide() {
        timeoutTask?.cancel()
        timeoutTask = nil
        panel?.orderOut(nil)
        panel = nil
        hostingController = nil
    }
}

// MARK: - Chooser view

private struct ComparisonChooserView: View {
    let payload: DictationPipeline.ComparisonPayload
    let onChoose: (DictationPipeline.ComparisonPayload.Candidate) -> Void
    let onDismiss: () -> Void

    var body: some View {
        let diff = WordDiff.compare(payload.primary.text, payload.secondary.text)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("Pick the better transcript", "اختر التفريغ الأفضل"))
                        .font(.headline)
                    Text(
                        L10n.t(
                            "Differences are highlighted. Your pick is pasted and counted.",
                            "الاختلافات مظللة. يُلصق اختيارك ويُحتسب.")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.t("Close without pasting", "إغلاق بلا لصق"))
                .accessibilityLabel(L10n.t("Close without pasting", "إغلاق بلا لصق"))
            }

            HStack(alignment: .top, spacing: 12) {
                CandidateCard(candidate: payload.primary, words: diff.a, onChoose: onChoose)
                CandidateCard(candidate: payload.secondary, words: diff.b, onChoose: onChoose)
            }

            Text(L10n.t("Closes without pasting after 45 seconds.", "يُغلق بلا لصق بعد 45 ثانية."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 624, height: 324)
        .appGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .environment(\.layoutDirection, L10n.layoutDirection)
    }
}

private struct CandidateCard: View {
    let candidate: DictationPipeline.ComparisonPayload.Candidate
    let words: [WordDiff.Word]
    let onChoose: (DictationPipeline.ComparisonPayload.Candidate) -> Void

    var body: some View {
        let rtl = TextDirection.isRightToLeft(candidate.text)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(candidate.providerName).font(.headline)
                    Text(String(format: "%.1f s", Double(candidate.transcribeMs) / 1000))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let lp = candidate.avgLogprob {
                    StatusChip(text: "\(Int((exp(lp) * 100).rounded()))%", color: .secondary)
                        .help(L10n.t("Model confidence", "ثقة الموديل"))
                }
            }

            ScrollView {
                Text(highlighted)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .multilineTextAlignment(rtl ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                    .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            }

            Button {
                onChoose(candidate)
            } label: {
                Text(L10n.t("Use This", "استخدم هذا")).frame(maxWidth: .infinity)
            }
            .appProminentButton()
            .controlSize(.large)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            Color(nsColor: .controlBackgroundColor).opacity(0.85),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// The transcript with words the other provider heard differently tinted.
    private var highlighted: AttributedString {
        var result = AttributedString()
        for (index, word) in words.enumerated() {
            var piece = AttributedString(word.text)
            if word.changed {
                piece.backgroundColor = AppColors.brand.opacity(0.22)
            }
            result += piece
            if index < words.count - 1 { result += AttributedString(" ") }
        }
        return words.isEmpty ? AttributedString(candidate.text) : result
    }
}
