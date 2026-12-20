import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TranscribeFilePane: View {
    @ObservedObject var appState: AppState
    @StateObject private var viewModel: TranscribeFileViewModel
    @State private var isTargeted = false
    @State private var geminiVocabText: String = ""
    @State private var speakerNames: [String: String] = [:]
    @State private var showRenameSpeakers = false

    init(appState: AppState) {
        self.appState = appState
        let vm = TranscribeFileViewModel(settings: appState.settings)
        _viewModel = StateObject(wrappedValue: vm)
    }

    var body: some View {
        DeskForm {
            Section {
                if let preview = viewModel.preview {
                    fileRow(preview)
                } else {
                    TranscribeFileDropZone(
                        isTargeted: $isTargeted,
                        onDropURLs: { urls in
                            Task { await viewModel.handleDrop(urls: urls) }
                        }, onChooseFile: chooseFile)
                }
            } footer: {
                FormFooter(
                    L10n.t(
                        "Transcribe a recording with any provider you have set up. One file at a time: the result is saved to History.",
                        "فرّغ تسجيلاً عبر أي مزوّد معدّ. ملف واحد في كل مرة: تُحفظ النتيجة في السجلّ."))
            }

            if let error = viewModel.errorMessage {
                Section { FormNotice(text: error, kind: .error) }
            }
            if let warning = viewModel.warningMessage {
                Section { FormNotice(text: warning) }
            }

            if viewModel.preview != nil {
                providerSection
                if viewModel.selectedProviderID == "google-gemini" {
                    GeminiOptionsSection(
                        mode: viewModel.geminiSettings.mode,
                        diarization: viewModel.geminiSettings.enableDiarization,
                        timestamps: viewModel.geminiSettings.enableTimestamps,
                        vocabularyText: $geminiVocabText,
                        setMode: { viewModel.setGeminiMode($0) },
                        setDiarization: { viewModel.setGeminiDiarization($0) },
                        setTimestamps: { viewModel.setGeminiTimestamps($0) }
                    )
                    .onChange(of: geminiVocabText) { _, newValue in viewModel.setGeminiVocabulary(from: newValue) }
                }
                Section(L10n.t("Output", "الإخراج")) {
                    if viewModel.selectedProviderID != "google-gemini" {
                        // The switch lives in Gemini options; elsewhere it shows why it is off.
                        Toggle(isOn: .constant(false)) {
                            Text(L10n.t("Speaker labels", "تحديد المتحدثين"))
                            Text(
                                L10n.t(
                                    "Only Google Gemini Transcribe can tell speakers apart.",
                                    "جيميناي فقط يميّز بين المتحدثين."))
                        }
                        .disabled(true)
                    }
                    Toggle(isOn: $viewModel.applyTextProcessing) {
                        Text(L10n.t("Apply text processing", "تطبيق معالجة النص"))
                        Text(
                            L10n.t(
                                "Off gives a faithful transcript to compare against.",
                                "إيقافها يعطي تفريغاً أميناً للمقارنة."))
                    }
                }
                actionSection
            }
            resultSection
        }
        .frame(maxWidth: .infinity)
        .onChange(of: appState.lastTranscribeFileAttemptID) { _, _ in speakerNames = [:] }
        .onAppear {
            geminiVocabText = viewModel.geminiSettings.customVocabulary.joined(separator: ", ")
            viewModel.onLog = { msg, level in appState.appendLog(msg, level: level) }
        }
        .onChange(of: appState.settings.gemini.customVocabulary) { _, new in
            let joined = new.joined(separator: ", ")
            if joined != geminiVocabText { geminiVocabText = joined }
        }
    }

    private func fileRow(_ preview: FilePreview) -> some View {
        HStack(spacing: 12) {
            IconTile(systemName: "waveform", size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(preview.fileName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(fileDetails(preview))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L10n.t("Replace…", "استبدال…"), action: chooseFile)
            Button {
                viewModel.preview = nil
                viewModel.errorMessage = nil
                viewModel.warningMessage = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(L10n.t("Remove file", "إزالة الملف"))
            .accessibilityLabel(L10n.t("Remove file", "إزالة الملف"))
        }
        .padding(.vertical, 4)
    }

    private func fileDetails(_ preview: FilePreview) -> String {
        var parts = [preview.format.uppercased()]
        if let dur = preview.durationSeconds {
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = dur >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
            formatter.unitsStyle = .abbreviated
            parts.append(formatter.string(from: dur) ?? String(format: "%.1fs", dur))
        }
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(preview.byteSize), countStyle: .file))
        return parts.joined(separator: " · ")
    }

    private var providerSection: some View {
        Section {
            DeskPicker(L10n.t("Provider", "المزوّد"), selection: $viewModel.selectedProviderID) {
                ForEach(ProviderRegistry.shared.all) { descriptor in
                    let incompatible: String? = viewModel.preview?.durationSeconds.flatMap { viewModel.incompatibilityReason(for: descriptor.id, duration: $0) }
                    let unavailable = viewModel.availabilityReason(for: descriptor.id)
                    let label = descriptor.displayName + (incompatible != nil ? " · \(L10n.t("Incompatible", "غير متوافق"))" : "") + (unavailable != nil ? " · \(L10n.t("Needs setup", "يحتاج إعداد"))" : "")
                    Text(label).tag(descriptor.id).disabled(incompatible != nil || unavailable != nil)
                }
            }
            .onChange(of: viewModel.selectedProviderID) { _, new in
                viewModel.selectProvider(new)
                geminiVocabText = viewModel.geminiSettings.customVocabulary.joined(separator: ", ")
            }
            if let dur = viewModel.preview?.durationSeconds,
                let reason = viewModel.incompatibilityReason(for: viewModel.selectedProviderID, duration: dur)
            {
                FormNotice(text: reason, kind: .error)
            }
            if let avail = viewModel.availabilityReason(for: viewModel.selectedProviderID) {
                FormNotice(text: avail)
            }
            if viewModel.selectedProviderID == "google-gemini" {
                LabeledContent(
                    L10n.t("Model", "الموديل"),
                    value: ModelCatalog.displayName(for: GeminiMicrophoneModel.recordedModelID))
            } else {
                DeskPicker(selection: $viewModel.selectedModel) {
                    ForEach(ProviderRegistry.shared.descriptor(for: viewModel.selectedProviderID).availableModels, id: \.self) { id in
                        Text(ModelCatalog.displayName(for: id)).tag(id)
                    }
                } label: {
                    Text(L10n.t("Model", "الموديل"))
                    if let hint = ModelCatalog.hint(for: viewModel.selectedModel) { Text(hint) }
                }
            }
            DeskPicker(
                L10n.t("Language", "اللغة"),
                selection: Binding(
                    get: { viewModel.selectedLanguage },
                    set: { new in
                        if viewModel.selectedProviderID == "google-gemini" {
                            viewModel.setGeminiLanguage(new)
                        } else {
                            viewModel.selectedLanguage = new
                        }
                    }
                )
            ) {
                ForEach(languageOptions, id: \.self) { code in
                    Text(viewModel.selectedProviderID == "google-gemini" ? GeminiLocaleCatalog.displayName(for: code) : code)
                        .tag(code)
                }
            }
        } header: {
            Text(L10n.t("Transcribe with", "فرّغ باستخدام"))
        }
    }

    private var languageOptions: [String] {
        switch viewModel.selectedProviderID {
        case "google": return ["ar-SA", "ar-EG", "ar-AE", "ar-KW", "ar-JO", "ar-IQ", "ar-MA", "ar-DZ", "en-US", "en-GB", "fr-FR"]
        case "google-gemini": return GeminiLocaleCatalog.selectableLocales
        case "inworld": return ["auto", "ar", "en"]
        case "elevenlabs": return ["auto", "ar", "en", "fr", "de", "es", "it", "tr"]
        case "cohere": return ["ar", "en"]
        case "openrouter": return OpenRouterTranscriber.languages
        case "azure-openai": return AzureOpenAITranscriber.languages
        case "azure-speech": return AzureSpeechTranscriber.languages
        default: return ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"]
        }
    }

    private var isBusy: Bool { appState.transcribeFileProgress.isBusy || viewModel.progress.isBusy }

    private var actionSection: some View {
        Section {
            HStack(spacing: 10) {
                progressLabel
                Spacer()
                if appState.transcribeFileProgress.isBusy {
                    Button(L10n.t("Cancel", "إلغاء"), role: .cancel) {
                        appState.cancelTranscribeFile()
                        viewModel.progress = .cancelled
                    }
                }
                Button {
                    Task { await transcribe() }
                } label: {
                    Label(L10n.t("Transcribe", "فرّغ"), systemImage: "waveform")
                }
                .appProminentButton()
                .disabled(!canTranscribe)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private var progressLabel: some View {
        if case .failed(let msg) = appState.transcribeFileProgress {
            FormNotice(text: msg, kind: .error)
        } else if let err = appState.transcribeFileError {
            FormNotice(text: err, kind: .error)
        } else if case .failed(let msg) = viewModel.progress {
            FormNotice(text: msg, kind: .error)
        } else if appState.transcribeFileProgress == .normalizing || viewModel.progress == .normalizing {
            busyLabel(L10n.t("Preparing audio…", "جارٍ تجهيز الصوت…"))
        } else if appState.transcribeFileProgress == .transcribing || viewModel.progress == .transcribing {
            busyLabel(L10n.t("Transcribing… long files can take a minute.", "جارٍ التفريغ… الملفات الطويلة قد تستغرق دقيقة."))
        } else if appState.transcribeFileProgress == .preparing {
            busyLabel(L10n.t("Starting…", "جارٍ البدء…"))
        } else {
            Text(L10n.t("The result is saved to History when done.", "تُحفظ النتيجة في السجلّ عند الانتهاء."))
                .foregroundStyle(.secondary)
        }
    }

    private func busyLabel(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private var canTranscribe: Bool {
        guard let preview = viewModel.preview else { return false }
        if appState.transcribeFileProgress.isBusy || viewModel.progress.isBusy { return false }
        if let dur = preview.durationSeconds,
            viewModel.incompatibilityReason(for: viewModel.selectedProviderID, duration: dur) != nil
        {
            return false
        }
        if viewModel.availabilityReason(for: viewModel.selectedProviderID) != nil { return false }
        if viewModel.selectedProviderID == "google-gemini" {
            if case .incompatible = viewModel.geminiSettings.validate() { return false }
        }
        return true
    }

    @ViewBuilder
    private var resultSection: some View {
        if let text = appState.transcribeFileResult ?? viewModel.resultText {
            let turns = resultSpeakerTurns
            let output = turns.map { labeledTranscript($0) } ?? text
            Section {
                if let turns {
                    SpeakerTurnsView(turns: turns, names: speakerNames)
                } else {
                    Text(text)
                        .textSelection(.enabled)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
                HStack(spacing: 8) {
                    Button {
                        ClipboardService.setText(output)
                        appState.appendLog(L10n.t("Copied transcript to clipboard", "نُسخ التفريغ إلى الحافظة"), level: .info)
                    } label: {
                        Label(L10n.t("Copy", "نسخ"), systemImage: "doc.on.doc")
                    }
                    Menu {
                        Button(L10n.t("Plain Text (.txt)", "نص عادي (.txt)")) { saveTranscript(text: output, format: "txt") }
                        Button("Markdown (.md)") { saveTranscript(text: output, format: "md") }
                        if canExportSubtitles {
                            Divider()
                            Button(L10n.t("Subtitles (.srt)", "ترجمة (.srt)")) { saveSubtitle(format: .srt, text: text) }
                            Button(L10n.t("Subtitles (.vtt)", "ترجمة (.vtt)")) { saveSubtitle(format: .vtt, text: text) }
                        }
                    } label: {
                        Label(L10n.t("Export", "تصدير"), systemImage: "square.and.arrow.up")
                    }
                    .fixedSize()
                    if let turns {
                        Button(L10n.t("Rename Speakers…", "تسمية المتحدثين…")) { showRenameSpeakers = true }
                            .sheet(isPresented: $showRenameSpeakers) {
                                RenameSpeakersSheet(
                                    speakers: SpeakerTurns.orderedSpeakers(in: turns),
                                    names: $speakerNames)
                            }
                    }
                    Spacer()
                }
            } header: {
                Text(L10n.t("Result", "النتيجة"))
            }
        } else if case .done = appState.transcribeFileProgress {
            Section(L10n.t("Result", "النتيجة")) {
                Label(
                    L10n.t("Done: the result is saved to History.", "تم: حُفظت النتيجة في السجلّ."),
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
            }
        }
    }

    /// Speaker turns of the last file result, shown only when the pasted text
    /// is the raw transcript (text processing rewrites it, so turns would not match).
    private var resultSpeakerTurns: [SpeakerTurn]? {
        guard let item = lastCompletedItem, let attemptID = appState.lastTranscribeFileAttemptID,
            let attempt = item.attempts.first(where: { $0.id == attemptID }),
            attempt.processingOutcome != .processed,
            let turns = attempt.speakerTurns, !turns.isEmpty
        else { return nil }
        return turns
    }

    private func labeledTranscript(_ turns: [SpeakerTurn]) -> String {
        let speakers = SpeakerTurns.orderedSpeakers(in: turns)
        return SpeakerTurns.labeledText(turns) {
            SpeakerTurnsView.displayName(for: $0, in: speakers, names: speakerNames)
        }
    }

    private var lastCompletedItem: HistoryItem? {
        guard let id = appState.lastTranscribeFileHistoryID else { return nil }
        return appState.transcriptionHistory.first(where: { $0.id == id })
    }

    private var canExportSubtitles: Bool {
        guard let item = lastCompletedItem else { return false }
        return TranscriptExporter.canExportSubtitles(for: item)
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType.wav,
            UTType.mp3,
            UTType(filenameExtension: "m4a") ?? UTType.audio,
            UTType(filenameExtension: "aac") ?? UTType.audio,
            UTType(filenameExtension: "aiff") ?? UTType.audio,
            UTType(filenameExtension: "aif") ?? UTType.audio,
        ]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = L10n.t("Choose Audio File", "اختر ملفاً صوتياً")
        panel.message = L10n.t("Supported: WAV, MP3, M4A, AAC, AIFF, AIF", "المدعومة: WAV، MP3، M4A، AAC، AIFF، AIF")
        if panel.runModal() == .OK, let url = panel.url {
            Task { await viewModel.handleSelectedFile(url: url) }
        }
    }

    private func transcribe() async {
        guard let preview = viewModel.preview else { return }
        let snap = viewModel.currentJobSnapshot()
        if let dur = preview.durationSeconds,
            let reason = viewModel.incompatibilityReason(for: snap.providerID, duration: dur)
        {
            viewModel.errorMessage = reason
            viewModel.progress = .failed(reason)
            return
        }
        if let avail = viewModel.availabilityReason(for: snap.providerID) {
            viewModel.errorMessage = avail
            viewModel.progress = .failed(avail)
            return
        }
        if snap.providerID == "google-gemini" {
            if case .incompatible(let reason) = viewModel.geminiSettings.validate() {
                viewModel.errorMessage = reason
                viewModel.progress = .failed(reason)
                return
            }
        }
        viewModel.progress = .transcribing
        viewModel.errorMessage = nil
        await appState.transcribeFile(fileURL: preview.fileURL, providerID: snap.providerID, model: snap.model, language: snap.language, options: snap.options, applyTextProcessing: snap.applyTextProcessing)
        if let err = appState.transcribeFileError {
            viewModel.errorMessage = err
            viewModel.progress = .failed(err)
        } else if let text = appState.transcribeFileResult {
            viewModel.resultText = text
            viewModel.progress = .done
        } else if appState.transcribeFileProgress == .cancelled {
            viewModel.progress = .cancelled
        } else if case .failed(let msg) = appState.transcribeFileProgress {
            viewModel.errorMessage = msg
            viewModel.progress = .failed(msg)
        }
    }

    private func saveTranscript(text: String, format: String) {
        let exportFormat: ExportFormat = format == "md" ? .markdown : .txt
        let content: String
        switch exportFormat {
        case .txt: content = TranscriptExporter.txtContent(for: text)
        case .markdown: content = TranscriptExporter.markdownContent(for: text)
        default: return
        }
        let item = lastCompletedItem
        let suggested = item.map { TranscriptExporter.suggestedFileName(for: $0, format: exportFormat) } ?? "transcript.\(format)"
        let ext = format == "md" ? "md" : "txt"
        TranscriptExporter.presentSavePanel(
            content: content, suggestedName: suggested, allowedExtensions: [ext],
            onSuccess: { url in
                appState.appendLog(L10n.t("Saved transcript to ", "حُفظ التفريغ في ") + url.lastPathComponent, level: .ok)
            },
            onFailure: { msg in
                appState.appendLog(L10n.t("Failed to save transcript: ", "فشل حفظ التفريغ: ") + msg, level: .error)
            })
    }

    private func saveSubtitle(format: ExportFormat, text: String) {
        guard let item = lastCompletedItem, let attempt = item.authoritativeAttempt() else { return }
        let content: String?
        switch format {
        case .srt: content = TranscriptExporter.srtContent(for: attempt)
        case .vtt: content = TranscriptExporter.vttContent(for: attempt)
        default: return
        }
        guard let content else {
            appState.appendLog(L10n.t("No subtitles available for this transcript", "لا تتوفر ترجمة مصاحبة لهذا التفريغ"), level: .warn)
            return
        }
        let suggested = TranscriptExporter.suggestedFileName(for: item, format: format)
        let ext = format == .srt ? "srt" : "vtt"
        TranscriptExporter.presentSavePanel(
            content: content, suggestedName: suggested, allowedExtensions: [ext],
            onSuccess: { url in
                appState.appendLog(L10n.t("Saved subtitles to ", "حُفظت الترجمة المصاحبة في ") + url.lastPathComponent, level: .ok)
            },
            onFailure: { msg in
                appState.appendLog(L10n.t("Failed to save subtitles: ", "فشل حفظ الترجمة: ") + msg, level: .error)
            })
    }
}
