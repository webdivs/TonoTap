import SwiftUI

/// Settings for one API-key-backed cloud provider (the Providers detail pane).
internal struct CloudProviderDetail: View {
    let descriptor: ProviderDescriptor
    @ObservedObject var appState: AppState
    /// Tells the list to re-check readiness after the key changes.
    var onReadinessChange: () -> Void = {}

    @State private var apiKey = ""
    @State private var showAPIKey = false
    @State private var isTestingKey = false
    @State private var testResultMessage = ""
    @State private var showTestResult = false
    @State private var apiKeyIsStored: Bool
    @State private var initialPrompt = ""
    @State private var geminiVocabText = ""
    @State private var keytermsText = ""
    @FocusState private var apiKeyFocused: Bool

    init(descriptor: ProviderDescriptor, appState: AppState, onReadinessChange: @escaping () -> Void = {}) {
        self.descriptor = descriptor
        self.appState = appState
        self.onReadinessChange = onReadinessChange
        self._apiKeyIsStored = State(initialValue: KeychainService.getAPIKey(for: descriptor.keychainAccount) != nil)
        if descriptor.id == "google-gemini" {
            self._geminiVocabText = State(initialValue: appState.settings.gemini.customVocabulary.joined(separator: ", "))
        }
        if descriptor.id == "elevenlabs" {
            self._keytermsText = State(initialValue: appState.settings.elevenLabs.keyterms.joined(separator: ", "))
        }
    }

    private var isDefault: Bool { appState.settings.activeProviderID == descriptor.id }
    private var gemini: GeminiProviderSettings { appState.settings.gemini }

    var body: some View {
        DeskForm {
            Section {
                ProviderDetailHeader(
                    providerID: descriptor.id, icon: descriptor.iconName, title: descriptor.displayName,
                    tagline: descriptor.localizedTagline, isDefault: isDefault
                ) {
                    appState.settings.activeProviderID = descriptor.id
                    appState.saveSettings()
                }
            }

            apiKeySection
            if isAzure { azureEndpointSection }

            Section(L10n.t("Transcription", "التفريغ")) {
                if descriptor.id == "google-gemini" {
                    LabeledContent(
                        L10n.t("Recorded & file model", "موديل التسجيلات والملفات"),
                        value: ModelCatalog.displayName(for: GeminiMicrophoneModel.recordedModelID))
                } else {
                    DeskPicker(selection: modelBinding) {
                        ForEach(descriptor.availableModels, id: \.self) { Text(ModelCatalog.displayName(for: $0)).tag($0) }
                    } label: {
                        Text(L10n.t("Model", "الموديل"))
                        if let hint = ModelCatalog.hint(for: modelBinding.wrappedValue) { Text(hint) }
                    }
                }
                DeskPicker(L10n.t("Language", "اللغة"), selection: languageBinding) {
                    ForEach(languageOptions, id: \.self) { code in
                        Text(descriptor.id == "google-gemini" ? GeminiLocaleCatalog.displayName(for: code) : code).tag(code)
                    }
                }
            }

            ModelComparisonSection(
                providerID: descriptor.id,
                models: descriptor.id == "google-gemini" ? [GeminiMicrophoneModel.recordedModelID] : descriptor.availableModels,
                selection: descriptor.id == "google-gemini" ? .constant(GeminiMicrophoneModel.recordedModelID) : modelBinding
            )

            if supportsPrompt {
                Section {
                    InitialPromptEditor(
                        text: $initialPrompt,
                        onUpdate: { writePromptToSettings() },
                        onCommit: { appState.saveSettings() })
                }
            }
            if descriptor.id == "elevenlabs" { elevenLabsSection }
            if descriptor.id == "inworld" { inworldSection }
            if descriptor.id == "google-gemini" { geminiSections }
        }
        .alert(L10n.t("Key Test", "اختبار المفتاح"), isPresented: $showTestResult) {
            Button("OK") {}
        } message: {
            Text(testResultMessage)
        }
        .onAppear {
            initialPrompt =
                descriptor.id == "openai"
                ? appState.settings.openAI.initialPrompt
                : appState.settings.groq.initialPrompt
        }
    }

    private var isAzure: Bool { descriptor.id == "azure-openai" || descriptor.id == "azure-speech" }

    private var azureEndpointBinding: Binding<String> {
        descriptor.id == "azure-openai"
            ? Binding(
                get: { appState.settings.azureOpenAI.endpoint },
                set: { appState.settings.azureOpenAI.endpoint = $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            : Binding(
                get: { appState.settings.azureSpeech.endpoint },
                set: { appState.settings.azureSpeech.endpoint = $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    }

    private var azureEndpointSection: some View {
        Section {
            TextField(
                L10n.t("Endpoint", "عنوان المورد"), text: azureEndpointBinding,
                prompt: Text(
                    descriptor.id == "azure-openai"
                        ? "https://<resource>.openai.azure.com"
                        : "https://<resource>.cognitiveservices.azure.com")
            )
            .environment(\.layoutDirection, .leftToRight)
            .onSubmit { appState.saveSettings() }
            if AzureEndpoint.needsWarning(azureEndpointBinding.wrappedValue) {
                Label(
                    L10n.t(
                        "This is not a Microsoft Azure address. Your API key and audio will be sent to this host. Continue only if you trust it.",
                        "هذا ليس عنوان Microsoft Azure. سيُرسل مفتاحك وصوتك إلى هذا الخادم. تابع فقط إن كنت تثق به."),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
            }
        } header: {
            Text(L10n.t("Azure resource", "مورد Azure"))
        } footer: {
            FormFooter(
                descriptor.id == "azure-openai"
                    ? L10n.t(
                        "Model names are deployment names on this resource. Find the endpoint and key under Keys and Endpoint in the Azure portal.",
                        "أسماء الموديلات هي أسماء النشر على هذا المورد. تجد العنوان والمفتاح في Keys and Endpoint داخل بوابة Azure.")
                    : L10n.t(
                        "MAI models need a Speech resource in a supported region such as East US. The free F0 tier covers only the standard model.",
                        "موديلات MAI تحتاج مورد Speech في منطقة مدعومة مثل East US. الباقة المجانية F0 تغطي الموديل القياسي فقط."))
        }
        .onDisappear { appState.saveSettings() }
    }

    /// Whisper-style providers that accept a conditioning prompt.
    private var supportsPrompt: Bool { descriptor.id == "groq" || descriptor.id == "openai" }

    private func writePromptToSettings() {
        if descriptor.id == "openai" {
            appState.settings.openAI.initialPrompt = initialPrompt
        } else {
            appState.settings.groq.initialPrompt = initialPrompt
        }
    }

    // MARK: - API key

    private var apiKeySection: some View {
        Section {
            HStack(spacing: 8) {
                Group {
                    let prompt = Text(
                        apiKeyIsStored
                            ? L10n.t("Stored in Keychain: paste to replace", "محفوظ في Keychain: الصق للاستبدال")
                            : L10n.t("Paste your API key", "الصق مفتاح API هنا"))
                    if showAPIKey {
                        TextField("API Key", text: $apiKey, prompt: prompt)
                    } else {
                        SecureField("API Key", text: $apiKey, prompt: prompt)
                    }
                }
                .labelsHidden()
                .focused($apiKeyFocused)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .onSubmit(saveKey)

                Button {
                    showAPIKey.toggle()
                } label: {
                    Image(systemName: showAPIKey ? "eye.slash" : "eye").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(showAPIKey ? L10n.t("Hide key", "إخفاء المفتاح") : L10n.t("Show key", "إظهار المفتاح"))
                .accessibilityLabel(showAPIKey ? L10n.t("Hide key", "إخفاء المفتاح") : L10n.t("Show key", "إظهار المفتاح"))
            }
            HStack(spacing: 8) {
                if apiKeyIsStored {
                    StatusChip(text: L10n.t("Saved", "محفوظ"), systemImage: "checkmark", color: .green)
                } else {
                    StatusChip(text: L10n.t("Not set", "غير مضبوط"), systemImage: "exclamationmark", color: .orange)
                }
                Spacer()
                if !apiKey.isEmpty {
                    Button(L10n.t("Save Key", "حفظ المفتاح"), action: saveKey)
                        .appProminentButton()
                }
                Button(action: testKey) {
                    if isTestingKey {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(L10n.t("Testing…", "جارٍ الاختبار…"))
                        }
                    } else {
                        Label(L10n.t("Test", "اختبار"), systemImage: "checkmark.circle")
                    }
                }
                .disabled(isTestingKey)
                if apiKeyIsStored {
                    Button(role: .destructive, action: removeKey) {
                        Label(L10n.t("Remove", "إزالة"), systemImage: "trash")
                    }
                }
            }
        } header: {
            Text(L10n.t("API key", "مفتاح API"))
        } footer: {
            FormFooter(
                L10n.t(
                    "Stored in your Mac’s Keychain. TonoTap never writes it to disk or to the log.",
                    "يُحفظ في Keychain على جهازك. لا يكتبه TonoTap في الملفات ولا في السجلّ."))
        }
    }

    // MARK: - Provider-specific

    private var elevenLabsSection: some View {
        let terms = GeminiProviderSettings.parseVocabulary(keytermsText)
        let valid = ElevenLabsTranscriber.validKeyterms(terms)
        let skipped = terms.count - valid.count
        return Section {
            Toggle(
                isOn: Binding(
                    get: { appState.settings.elevenLabs.removeFillers },
                    set: {
                        appState.settings.elevenLabs.removeFillers = $0
                        appState.saveSettings()
                    }
                )
            ) {
                Text(L10n.t("Remove filler words", "حذف كلمات الحشو"))
                Text(
                    L10n.t(
                        "Drops ums, repeats and false starts before pasting. Scribe v3 may also rewrite dialect as formal Arabic.",
                        "يحذف التأتأة والتكرار والبدايات الخاطئة قبل اللصق. سكرايب v3 قد يحوّل اللهجة إلى الفصحى أيضاً."))
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.t("Key terms", "مصطلحات مهمة"))
                    Spacer()
                    Text("\(valid.count) / 1,000")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                }
                TextField(
                    "", text: $keytermsText,
                    prompt: Text(L10n.t("Comma-separated: TonoTap, SwiftUI, Hassan", "مفصولة بفواصل: TonoTap، SwiftUI، حسن")),
                    axis: .vertical
                )
                .labelsHidden()
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
                .onChange(of: keytermsText) { _, newValue in
                    appState.settings.elevenLabs.keyterms = GeminiProviderSettings.parseVocabulary(newValue)
                    appState.saveSettings()
                }
                if skipped > 0 {
                    FormNotice(
                        text: L10n.t(
                            "\(skipped) term(s) skipped: each term must be under 50 characters and at most 5 words, with no repeats.",
                            "تم تخطي \(skipped) مصطلح: يجب أن يكون كل مصطلح أقل من 50 حرفاً و5 كلمات كحد أقصى، بلا تكرار."))
                }
            }
        } header: {
            Text(L10n.t("Accuracy", "الدقة"))
        } footer: {
            FormFooter(
                L10n.t(
                    "Key terms help Scribe spell names and technical words exactly. While any are set, ElevenLabs adds $0.05 per hour of audio (about a quarter more).",
                    "المصطلحات المهمة تساعد Scribe على كتابة الأسماء والكلمات التقنية بدقة. ما دامت موجودة، تضيف ElevenLabs ‏0.05$ لكل ساعة صوت (حوالي الربع)."))
        }
    }

    private var inworldSection: some View {
        Section {
            Toggle(
                L10n.t("Voice Profile", "بصمة الصوت"),
                isOn: Binding(
                    get: { appState.settings.inworld.enableVoiceProfile },
                    set: {
                        appState.settings.inworld.enableVoiceProfile = $0
                        appState.saveSettings()
                    }
                ))
            Stepper(
                value: Binding(
                    get: { appState.settings.inworld.voiceProfileTopN },
                    set: {
                        appState.settings.inworld.voiceProfileTopN = min(max($0, 1), 10)
                        appState.saveSettings()
                    }
                ), in: 1...10
            ) {
                LabeledContent(L10n.t("Top labels", "عدد التصنيفات"), value: "\(appState.settings.inworld.voiceProfileTopN)")
            }
            LabeledContent(L10n.t("Threshold", "العتبة")) {
                Slider(
                    value: Binding(
                        get: { appState.settings.inworld.voiceProfileThreshold },
                        set: {
                            appState.settings.inworld.voiceProfileThreshold = $0
                            appState.saveSettings()
                        }
                    ), in: 0...1, step: 0.05
                )
                .frame(maxWidth: 220)
                .accessibilityLabel(L10n.t("Voice Profile threshold", "عتبة بصمة الصوت"))
            }
        } header: {
            Text(L10n.t("Voice Profile", "بصمة الصوت"))
        } footer: {
            FormFooter(
                L10n.t(
                    "Results appear in the menu after an Inworld transcription.",
                    "تظهر النتائج في القائمة بعد كل تفريغ عبر Inworld."))
        }
    }

    @ViewBuilder
    private var geminiSections: some View {
        Section {
            DeskPicker(
                L10n.t("Microphone model", "موديل الميكروفون"),
                selection: Binding(
                    get: { gemini.microphoneModel },
                    set: {
                        appState.settings.gemini.microphoneModel = $0
                        appState.saveSettings()
                    }
                )
            ) {
                Text(ModelCatalog.displayName(for: GeminiMicrophoneModel.live.rawValue)).tag(GeminiMicrophoneModel.live)
                Text(ModelCatalog.displayName(for: GeminiMicrophoneModel.standard.rawValue)).tag(GeminiMicrophoneModel.standard)
            }
            if gemini.microphoneModel == .live && (gemini.enableDiarization || gemini.enableTimestamps) {
                Label(
                    L10n.t(
                        "Speaker labels and word timestamps need the recorded-audio model, so microphone recordings use it while they are on.",
                        "تحديد المتحدثين والطوابع الزمنية يتطلبان موديل التسجيلات، لذا تستخدمه تسجيلات الميكروفون ما داما مفعّلين."),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
            }
        } header: {
            Text(L10n.t("Microphone", "الميكروفون"))
        } footer: {
            FormFooter(
                L10n.t(
                    "Live streams your voice while you speak and shows the text as it arrives. If Live can't finish, TonoTap retries once with the recorded-audio model. Files, History and A/B always use the recorded-audio model.",
                    "المباشر يبث صوتك أثناء التحدث ويعرض النص فور وصوله. إذا تعذّر إكماله يعيد TonoTap المحاولة مرة واحدة بموديل التسجيلات. الملفات والسجل وA/B تستخدم دائماً موديل التسجيلات."))
        }

        GeminiOptionsSection(
            mode: gemini.mode,
            diarization: gemini.enableDiarization,
            timestamps: gemini.enableTimestamps,
            vocabularyText: $geminiVocabText,
            setMode: {
                appState.settings.gemini.setMode($0)
                appState.saveSettings()
            },
            setDiarization: {
                appState.settings.gemini.enableDiarization = $0
                appState.saveSettings()
            },
            setTimestamps: {
                appState.settings.gemini.enableTimestamps = $0
                appState.saveSettings()
            }
        )
        .onChange(of: geminiVocabText) { _, newValue in
            appState.settings.gemini.customVocabulary = GeminiProviderSettings.parseVocabulary(newValue)
            appState.saveSettings()
        }
    }

    // MARK: - Bindings

    private var modelBinding: Binding<String> {
        switch descriptor.id {
        case "google":
            Binding(
                get: { appState.settings.google.model },
                set: {
                    appState.settings.google.model = $0
                    appState.saveSettings()
                })
        case "inworld":
            Binding(
                get: { appState.settings.inworld.model },
                set: {
                    appState.settings.inworld.model = $0
                    appState.saveSettings()
                })
        case "elevenlabs":
            Binding(
                get: { appState.settings.elevenLabs.model },
                set: {
                    appState.settings.elevenLabs.model = $0
                    appState.saveSettings()
                })
        case "openai":
            Binding(
                get: { appState.settings.openAI.model },
                set: {
                    appState.settings.openAI.model = $0
                    appState.saveSettings()
                })
        case "cohere":
            Binding(
                get: { appState.settings.cohere.model },
                set: {
                    appState.settings.cohere.model = $0
                    appState.saveSettings()
                })
        case "openrouter":
            Binding(
                get: { appState.settings.openRouter.model },
                set: {
                    appState.settings.openRouter.model = $0
                    appState.saveSettings()
                })
        case "azure-openai":
            Binding(
                get: { appState.settings.azureOpenAI.model },
                set: {
                    appState.settings.azureOpenAI.model = $0
                    appState.saveSettings()
                })
        case "azure-speech":
            Binding(
                get: { appState.settings.azureSpeech.model },
                set: {
                    appState.settings.azureSpeech.model = $0
                    appState.saveSettings()
                })
        default:
            Binding(
                get: { appState.settings.groq.model },
                set: {
                    appState.settings.groq.model = $0
                    appState.saveSettings()
                })
        }
    }

    private var languageBinding: Binding<String> {
        switch descriptor.id {
        case "google":
            Binding(
                get: { appState.settings.google.languageCode },
                set: {
                    appState.settings.google.languageCode = $0
                    appState.saveSettings()
                })
        case "google-gemini":
            Binding(
                get: { appState.settings.gemini.language },
                set: {
                    appState.settings.gemini.language = $0
                    appState.saveSettings()
                })
        case "inworld":
            Binding(
                get: { appState.settings.inworld.language },
                set: {
                    appState.settings.inworld.language = $0
                    appState.saveSettings()
                })
        case "elevenlabs":
            Binding(
                get: { appState.settings.elevenLabs.language },
                set: {
                    appState.settings.elevenLabs.language = $0
                    appState.saveSettings()
                })
        case "openai":
            Binding(
                get: { appState.settings.openAI.language },
                set: {
                    appState.settings.openAI.language = $0
                    appState.saveSettings()
                })
        case "cohere":
            Binding(
                get: { appState.settings.cohere.language },
                set: {
                    appState.settings.cohere.language = $0
                    appState.saveSettings()
                })
        case "openrouter":
            Binding(
                get: { appState.settings.openRouter.language },
                set: {
                    appState.settings.openRouter.language = $0
                    appState.saveSettings()
                })
        case "azure-openai":
            Binding(
                get: { appState.settings.azureOpenAI.language },
                set: {
                    appState.settings.azureOpenAI.language = $0
                    appState.saveSettings()
                })
        case "azure-speech":
            Binding(
                get: { appState.settings.azureSpeech.language },
                set: {
                    appState.settings.azureSpeech.language = $0
                    appState.saveSettings()
                })
        default:
            Binding(
                get: { appState.settings.groq.language },
                set: {
                    appState.settings.groq.language = $0
                    appState.saveSettings()
                })
        }
    }

    private var languageOptions: [String] {
        switch descriptor.id {
        case "google": ["ar-SA", "ar-EG", "ar-AE", "ar-KW", "ar-JO", "ar-IQ", "ar-MA", "ar-DZ", "en-US", "en-GB", "fr-FR"]
        case "google-gemini": GeminiLocaleCatalog.selectableLocales
        case "inworld": ["auto", "ar", "en"]
        case "elevenlabs": ["auto", "ar", "en", "fr", "de", "es", "it", "tr"]
        case "cohere": ["ar", "en"]
        case "openrouter": OpenRouterTranscriber.languages
        case "azure-openai": AzureOpenAITranscriber.languages
        case "azure-speech": AzureSpeechTranscriber.languages
        default: ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"]
        }
    }

    // MARK: - Actions

    private func saveKey() {
        apiKeyFocused = false
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if KeychainService.setAPIKey(trimmed, for: descriptor.keychainAccount) {
            apiKeyIsStored = true
            apiKey = ""
            appState.appendLog("\(descriptor.displayName) API key saved.", level: .ok)
            appState.apiKeyChanged(forProvider: descriptor.id)
            onReadinessChange()
        } else {
            appState.lastError = "Failed to save \(descriptor.displayName) API key to Keychain."
            appState.appendLog("Failed to save \(descriptor.displayName) API key to Keychain.", level: .error)
        }
    }

    private func removeKey() {
        guard KeychainService.deleteAPIKey(for: descriptor.keychainAccount) else {
            appState.lastError = "Failed to remove \(descriptor.displayName) API key from Keychain."
            appState.appendLog("Failed to remove \(descriptor.displayName) API key from Keychain.", level: .error)
            return
        }
        apiKeyIsStored = false
        apiKey = ""
        appState.appendLog("\(descriptor.displayName) API key cleared.", level: .warn)
        appState.apiKeyChanged(forProvider: descriptor.id)
        onReadinessChange()
    }

    private func testKey() {
        apiKeyFocused = false
        let keyToTest = apiKey.isEmpty ? KeychainService.getAPIKey(for: descriptor.keychainAccount) : apiKey
        guard let key = keyToTest?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            testResultMessage = L10n.t(
                "No API key to test. Enter one above first.",
                "لا يوجد مفتاح للاختبار. أدخل واحداً أولاً.")
            showTestResult = true
            return
        }
        isTestingKey = true
        Task { @MainActor in
            defer { isTestingKey = false }
            appState.appendLog("Testing \(descriptor.displayName) API key…")
            do {
                let numSamples = 16000 * 100 / 1000
                let wav = WAVBuilder.buildWAV(pcmData: Data(count: numSamples * 2), sampleRate: 16000, channels: 1)
                let transcriber = descriptor.makeTranscriber(
                    key, descriptor.defaultModel, descriptor.defaultLanguage,
                    appState.settings.connectionOptions(forProvider: descriptor.id))
                _ = try await transcriber.transcribe(
                    audioData: wav, model: descriptor.defaultModel,
                    language: descriptor.defaultLanguage)
                testResultMessage = L10n.t("API key is valid.", "المفتاح صالح.")
                appState.appendLog("\(descriptor.displayName) key test: valid.", level: .ok)
            } catch TranscriptionError.serverError(let code, _) {
                testResultMessage =
                    code == 401
                    ? L10n.t("Invalid API key (401 Unauthorized).", "مفتاح غير صالح (401).")
                    : L10n.t("Server error (\(code)). Check your key.", "خطأ من الخادم (\(code)). تحقق من المفتاح.")
                appState.appendLog("\(descriptor.displayName) key test: error \(code).", level: .error)
            } catch {
                testResultMessage = L10n.t("Connection error: ", "خطأ اتصال: ") + error.localizedDescription
                appState.appendLog("\(descriptor.displayName) key test: \(error.localizedDescription)", level: .error)
            }
            showTestResult = true
        }
    }
}
