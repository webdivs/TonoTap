import SwiftUI

struct ReTranscribeSheet: View {
    let item: HistoryItem
    let sourceAttempt: TranscriptionAttempt
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var appState: AppState

    @State private var selectedProviderID: String
    @State private var selectedModel: String
    @State private var selectedLanguage: String
    @State private var providerOptions: [String: String]
    @State private var applyTextProcessing: Bool = false
    @State private var geminiSettings: GeminiProviderSettings
    @State private var geminiVocabText: String
    @State private var submitted = false

    init(item: HistoryItem, sourceAttempt: TranscriptionAttempt, appState: AppState) {
        self.item = item
        self.sourceAttempt = sourceAttempt
        self.appState = appState
        _selectedProviderID = State(initialValue: sourceAttempt.providerID)
        _selectedModel = State(
            initialValue: GeminiMicrophoneModel.recordedModel(
                providerID: sourceAttempt.providerID, model: sourceAttempt.modelName
            ))
        _selectedLanguage = State(initialValue: sourceAttempt.languageCode)
        _providerOptions = State(initialValue: sourceAttempt.providerOptions)
        _applyTextProcessing = State(initialValue: false)
        let g: GeminiProviderSettings
        if sourceAttempt.providerID == "google-gemini" {
            g = GeminiProviderSettings.fromProviderOptions(sourceAttempt.providerOptions, fallback: GeminiProviderSettings())
        } else {
            g = GeminiProviderSettings()
        }
        _geminiSettings = State(initialValue: g)
        _geminiVocabText = State(initialValue: g.customVocabulary.joined(separator: ", "))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("Re-transcribe", "إعادة التفريغ")).font(.title3.weight(.semibold))
                        Text(
                            L10n.t(
                                "Send this recording again with any provider and options. A new attempt is added; the current text stays until you choose.",
                                "أرسل هذا التسجيل مجدداً بأي مزوّد وخيارات. تُضاف محاولة جديدة ويبقى النص الحالي حتى تختار.")
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                providerSection
                if selectedProviderID == "google-gemini" {
                    GeminiOptionsSection(
                        mode: geminiSettings.mode,
                        diarization: geminiSettings.enableDiarization,
                        timestamps: geminiSettings.enableTimestamps,
                        vocabularyText: $geminiVocabText,
                        setMode: { new in
                            geminiSettings.setMode(new)
                            providerOptions = geminiSettings.toProviderOptions()
                            geminiVocabText = geminiSettings.customVocabulary.joined(separator: ", ")
                        },
                        setDiarization: { new in
                            guard geminiSettings.mode == .verbatim else { return }
                            geminiSettings.enableDiarization = new
                            providerOptions = geminiSettings.toProviderOptions()
                        },
                        setTimestamps: { new in
                            guard geminiSettings.mode == .verbatim else { return }
                            geminiSettings.enableTimestamps = new
                            providerOptions = geminiSettings.toProviderOptions()
                        }
                    )
                    .onChange(of: geminiVocabText) { _, new in
                        geminiSettings.customVocabulary = GeminiProviderSettings.parseVocabulary(new)
                        providerOptions = geminiSettings.toProviderOptions()
                    }
                }
                Section(L10n.t("Output", "الإخراج")) {
                    Toggle(isOn: $applyTextProcessing) {
                        Text(L10n.t("Apply text processing", "تطبيق معالجة النص"))
                        Text(L10n.t("Off by default so the comparison is fair.", "متوقف افتراضياً لتكون المقارنة عادلة."))
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            footer
        }
        .frame(width: 540, height: 600)
        .environment(\.layoutDirection, L10n.layoutDirection)
        .environment(\.locale, L10n.locale)
        .onChange(of: selectedProviderID) { _, new in
            let desc = ProviderRegistry.shared.descriptor(for: new)
            if new == "local-whisper" {
                let configured = appState.settings.localWhisper.selectedModelID
                if WhisperModelManager.downloadedModelPath(for: configured) != nil {
                    selectedModel = configured
                } else if let firstAvailable = desc.availableModels.first(where: { WhisperModelManager.downloadedModelPath(for: $0) != nil }) {
                    selectedModel = firstAvailable
                } else {
                    selectedModel = desc.defaultModel
                }
                selectedLanguage = desc.defaultLanguage
            } else {
                selectedModel = desc.defaultModel
                selectedLanguage = desc.defaultLanguage
            }
            if new == "google-gemini" {
                providerOptions = geminiSettings.toProviderOptions()
            } else {
                providerOptions = [:]
            }
        }
    }

    func isProviderRowAvailable(_ desc: ProviderDescriptor) -> String? {
        if desc.id == "local-whisper" {
            let hasAny = desc.availableModels.contains { WhisperModelManager.downloadedModelPath(for: $0) != nil }
            if !hasAny {
                return L10n.t("Local model not downloaded: download in Providers.", "النموذج المحلي غير منزّل: نزّله من المزوّدين.")
            }
            return nil
        }
        if desc.keychainAccount.isEmpty { return nil }
        if KeychainService.getAPIKey(for: desc.keychainAccount) == nil {
            return L10n.t("Missing API key: set in Providers → ", "مفتاح API مفقود: اضبطه في المزوّدون ← ") + desc.displayName + "."
        }
        return nil
    }

    private var providerSection: some View {
        Section(L10n.t("Transcribe with", "فرّغ باستخدام")) {
            Picker(L10n.t("Provider", "المزوّد"), selection: $selectedProviderID) {
                ForEach(ProviderRegistry.shared.all) { desc in
                    let duration = item.audioAsset?.durationSeconds ?? 0
                    let opts = desc.id == "google-gemini" ? geminiSettings.toProviderOptions() : (desc.id == selectedProviderID ? providerOptions : [:])
                    let validation = desc.validate(requestSeconds: duration, options: opts)
                    let incompatible: String? = {
                        if case .incompatible(let r) = validation { return r }
                        return nil
                    }()
                    let available: String? = isProviderRowAvailable(desc)
                    let label = desc.displayName + (incompatible != nil ? " · \(L10n.t("Incompatible", "غير متوافق"))" : "") + (available != nil ? " · \(L10n.t("Needs setup", "يحتاج إعداد"))" : "")
                    Text(label).tag(desc.id).disabled(incompatible != nil || available != nil)
                }
            }
            if let reason = incompatibilityReason { FormNotice(text: reason, kind: .error) }
            if let avail = availabilityReason { FormNotice(text: avail) }
            if selectedProviderID == "google-gemini" {
                LabeledContent(
                    L10n.t("Model", "الموديل"),
                    value: ModelCatalog.displayName(for: GeminiMicrophoneModel.recordedModelID))
            } else {
                Picker(L10n.t("Model", "الموديل"), selection: $selectedModel) {
                    ForEach(ProviderRegistry.shared.descriptor(for: selectedProviderID).availableModels, id: \.self) { id in
                        Text(ModelCatalog.displayName(for: id)).tag(id)
                    }
                }
            }
            Picker(
                L10n.t("Language", "اللغة"),
                selection: Binding(
                    get: { selectedLanguage },
                    set: { new in
                        selectedLanguage = new
                        if selectedProviderID == "google-gemini" {
                            geminiSettings.language = new
                            providerOptions = geminiSettings.toProviderOptions()
                        }
                    }
                )
            ) {
                ForEach(languageOptions, id: \.self) { code in
                    Text(selectedProviderID == "google-gemini" ? GeminiLocaleCatalog.displayName(for: code) : code).tag(code)
                }
            }
        }
    }

    private var languageOptions: [String] {
        switch selectedProviderID {
        case "google": return ["ar-SA", "ar-EG", "ar-AE", "en-US", "en-GB", "fr-FR"]
        case "google-gemini": return GeminiLocaleCatalog.selectableLocales
        case "inworld": return ["auto", "ar", "en"]
        case "elevenlabs": return ["auto", "ar", "en"]
        case "cohere": return ["ar", "en"]
        case "openrouter": return ["auto", "ar", "en"]
        case "azure-openai": return ["auto", "ar", "en"]
        case "azure-speech": return ["auto", "ar-EG", "ar-SA", "en-US"]
        default: return ["ar", "en"]
        }
    }

    func currentSnapshot() -> (providerID: String, model: String, language: String, options: [String: String], applyTextProcessing: Bool) {
        let opts: [String: String] = selectedProviderID == "google-gemini" ? geminiSettings.toProviderOptions() : providerOptions
        return (selectedProviderID, selectedModel, selectedLanguage, opts, applyTextProcessing)
    }

    private var footer: some View {
        HStack {
            Button(L10n.t("Cancel", "إلغاء"), role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(L10n.t("Transcribe", "فرّغ")) {
                guard !submitted else { return }
                submitted = true
                let snap = currentSnapshot()
                dismiss()
                Task {
                    await appState.reTranscribe(historyID: item.id, attemptID: sourceAttempt.id, providerID: snap.providerID, model: snap.model, language: snap.language, options: snap.options, applyTextProcessing: snap.applyTextProcessing)
                }
            }
            .appProminentButton()
            .keyboardShortcut(.defaultAction)
            .disabled(!canConfirm || submitted)
        }
        .padding(16)
    }

    private var canConfirm: Bool {
        if selectedProviderID == "google-gemini" {
            if case .incompatible = geminiSettings.validate() { return false }
        }
        if let reason = incompatibilityReason { return reason.isEmpty ? true : false }
        if availabilityReason != nil { return false }
        return true
    }

    private var incompatibilityReason: String? {
        let duration = item.audioAsset?.durationSeconds ?? 0
        let opts: [String: String] = selectedProviderID == "google-gemini" ? geminiSettings.toProviderOptions() : providerOptions
        let desc = ProviderRegistry.shared.descriptor(for: selectedProviderID)
        let result = desc.validate(requestSeconds: duration, options: opts)
        if case .incompatible(let r) = result { return r }
        return nil
    }

    private var availabilityReason: String? {
        availabilityReason(for: selectedProviderID, model: selectedModel)
    }

    private func availabilityReason(for providerID: String, model: String) -> String? {
        let desc = ProviderRegistry.shared.descriptor(for: providerID)
        if desc.id == "local-whisper" {
            if WhisperModelManager.downloadedModelPath(for: model) == nil {
                return L10n.t("Local model not downloaded: download in Providers.", "النموذج المحلي غير منزّل: نزّله من المزوّدين.")
            }
            return nil
        }
        if desc.keychainAccount.isEmpty { return nil }
        if KeychainService.getAPIKey(for: desc.keychainAccount) == nil {
            return L10n.t("Missing API key: set in Providers → ", "مفتاح API مفقود: اضبطه في المزوّدون ← ") + desc.displayName + "."
        }
        return nil
    }
}
