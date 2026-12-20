import SwiftUI

/// The selected History recording: header + actions, player, transcript, attempts.
struct HistoryDetailView: View {
    @ObservedObject var appState: AppState
    let item: HistoryItem
    let onReTranscribe: (TranscriptionAttempt) -> Void
    let onDelete: () -> Void

    @StateObject private var player = AudioPlaybackModel()
    @State private var showRaw = false

    private var viewModel: HistoryItemViewModel {
        HistoryItemViewModel(
            item: item, store: AudioAssetStore.shared,
            whisperAvailable: WhisperModelManager.downloadedModelPath(
                for: appState.settings.localWhisper.selectedModelID) != nil)
    }

    private var authoritative: TranscriptionAttempt? { item.authoritativeAttempt() }
    private var isInFlight: Bool { appState.isHistoryItemInFlight(item.id) }

    var body: some View {
        let vm = viewModel
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(vm)
                if vm.isAudioAvailable {
                    AudioPlayerBar(model: player)
                } else if item.audioAsset != nil {
                    FormNotice(
                        text: L10n.t(
                            "The audio for this recording was removed by storage cleanup. Retry and re-transcribe are unavailable.",
                            "حُذف صوت هذا التسجيل بتنظيف التخزين. إعادة المحاولة وإعادة التفريغ غير متاحتين."))
                }
                transcriptSection
                attemptsSection(vm)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .padding(.top, 4)
        }
        .onAppear { player.load(vm.isAudioAvailable ? appState.audioURL(for: item) : nil) }
        .onDisappear { player.stop() }
    }

    // MARK: - Header

    private func header(_ vm: HistoryItemViewModel) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer()
            HStack(spacing: 12) {
                Button(action: copyAuthoritative) { Image(systemName: "doc.on.doc") }
                    .help(L10n.t("Copy transcript", "نسخ النص"))
                    .accessibilityLabel(L10n.t("Copy transcript", "نسخ النص"))
                    .disabled(authoritativeText.isEmpty)
                exportMenu
                Button {
                    if let attempt = authoritative ?? item.attempts.last { onReTranscribe(attempt) }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .help(L10n.t("Re-transcribe…", "إعادة التفريغ…"))
                .accessibilityLabel(L10n.t("Re-transcribe", "إعادة التفريغ"))
                .disabled(!vm.isAudioAvailable || isInFlight || item.attempts.isEmpty)
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash").foregroundStyle(.red)
                }
                .help(L10n.t("Delete…", "حذف…"))
                .accessibilityLabel(L10n.t("Delete", "حذف"))
            }
            .buttonStyle(.borderless)
            .font(.system(size: 14))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .appGlass(in: Capsule())
        }
    }

    private var exportMenu: some View {
        Menu {
            Button(L10n.t("Plain Text (.txt)", "نص عادي (.txt)")) { saveTranscript(.txt) }
            Button("Markdown (.md)") { saveTranscript(.markdown) }
            if TranscriptExporter.canExportSubtitles(for: item) {
                Divider()
                Button(L10n.t("Subtitles (.srt)", "ترجمة (.srt)")) { saveSubtitle(.srt) }
                Button(L10n.t("Subtitles (.vtt)", "ترجمة (.vtt)")) { saveSubtitle(.vtt) }
            }
            Divider()
            Button(L10n.t("Audio (.wav)…", "الصوت (.wav)…")) { HistoryAudioExporter.export(item, appState: appState) }
                .disabled(item.audioAsset == nil)
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("Export", "تصدير"))
        .accessibilityLabel(L10n.t("Export", "تصدير"))
        .disabled(authoritativeText.isEmpty && item.audioAsset == nil)
    }

    private var title: String {
        if let name = item.audioAsset?.originalFileName, !name.isEmpty { return name }
        return item.audioAsset?.source == .importedFile
            ? L10n.t("Imported file", "ملف مستورد")
            : L10n.t("Microphone recording", "تسجيل من الميكروفون")
    }

    private var subtitle: String {
        var parts = [item.createdAt.formatted(date: .abbreviated, time: .shortened)]
        if let duration = item.audioAsset?.durationSeconds {
            parts.append(duration < 60 ? String(format: "%.1f s", duration) : AudioPlaybackModel.format(duration))
        }
        if let source = item.audioAsset?.source {
            parts.append(source == .importedFile ? L10n.t("Imported file", "ملف مستورد") : L10n.t("Microphone", "الميكروفون"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Transcript

    private var authoritativeText: String { TranscriptExporter.authoritativeText(for: item) ?? "" }

    private var displayedText: String {
        guard let attempt = authoritative else { return "" }
        if showRaw, let raw = attempt.rawText { return raw }
        return authoritativeText
    }

    @ViewBuilder
    private var transcriptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("Transcript", "النص")).font(.headline)
                Spacer()
                if let attempt = authoritative, attempt.rawText != nil, attempt.processedText != nil {
                    Picker(L10n.t("Version", "النسخة"), selection: $showRaw) {
                        Text(L10n.t("Processed", "المعالَج")).tag(false)
                        Text(L10n.t("Raw", "الخام")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            let text = displayedText
            Group {
                if text.isEmpty {
                    Text(
                        isInFlight || item.attempts.contains { $0.status == .pending }
                            ? L10n.t("Transcribing…", "جارٍ التفريغ…")
                            : L10n.t("No transcript yet.", "لا نص بعد.")
                    )
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    let rtl = TextDirection.isRightToLeft(text)
                    Text(text)
                        .font(.system(size: 14))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .multilineTextAlignment(rtl ? .trailing : .leading)
                        .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                }
            }
            .padding(14)
            .background(
                Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07)))
        }
    }

    // MARK: - Attempts

    private func attemptsSection(_ vm: HistoryItemViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("Attempts", "المحاولات")).font(.headline)
            VStack(spacing: 0) {
                let attempts = vm.chronologicalAttempts
                ForEach(attempts) { attempt in
                    HistoryAttemptRow(
                        appState: appState,
                        item: item,
                        attempt: attempt,
                        isAudioAvailable: vm.isAudioAvailable,
                        showsOfflineFallback: vm.showsOfflineFallback(for: attempt),
                        isInFlight: isInFlight,
                        onReTranscribe: { onReTranscribe(attempt) }
                    )
                    if attempt.id != attempts.last?.id {
                        Divider().padding(.leading, 38)
                    }
                }
            }
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07)))
        }
    }

    // MARK: - Actions

    private func copyAuthoritative() {
        guard !authoritativeText.isEmpty else { return }
        ClipboardService.setText(authoritativeText)
        appState.appendLog("Copied transcript to clipboard", level: .info)
    }

    private func saveTranscript(_ format: ExportFormat) {
        let text = authoritativeText
        guard !text.isEmpty else { return }
        let content = format == .markdown ? TranscriptExporter.markdownContent(for: text) : TranscriptExporter.txtContent(for: text)
        let suggested = TranscriptExporter.suggestedFileName(for: item, format: format)
        TranscriptExporter.presentSavePanel(
            content: content, suggestedName: suggested,
            allowedExtensions: [format == .markdown ? "md" : "txt"],
            onSuccess: { url in
                appState.appendLog("Saved transcript to \(url.lastPathComponent)", level: .ok)
            },
            onFailure: { msg in
                appState.appendLog("Failed to save transcript: \(msg)", level: .error)
                appState.historyActionError = L10n.t("Failed to save transcript: ", "فشل حفظ التفريغ: ") + msg
            })
    }

    private func saveSubtitle(_ format: ExportFormat) {
        guard let attempt = authoritative else { return }
        let content = format == .srt ? TranscriptExporter.srtContent(for: attempt) : TranscriptExporter.vttContent(for: attempt)
        guard let content else {
            appState.appendLog("No subtitles available for this transcript", level: .warn)
            appState.historyActionError = L10n.t(
                "This transcript has no word timestamps, so subtitles can't be made.",
                "لا يحتوي هذا التفريغ على طوابع زمنية، لذا لا يمكن إنشاء ترجمة.")
            return
        }
        let suggested = TranscriptExporter.suggestedFileName(for: item, format: format)
        TranscriptExporter.presentSavePanel(
            content: content, suggestedName: suggested,
            allowedExtensions: [format == .srt ? "srt" : "vtt"],
            onSuccess: { url in
                appState.appendLog("Saved subtitles to \(url.lastPathComponent)", level: .ok)
            },
            onFailure: { msg in
                appState.appendLog("Failed to save subtitles: \(msg)", level: .error)
                appState.historyActionError = L10n.t("Failed to save subtitles: ", "فشل حفظ الترجمة: ") + msg
            })
    }
}
