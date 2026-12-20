import SwiftUI

internal struct GeneralSettingsPane: View {
    @ObservedObject var appState: AppState
    @Environment(\.openWindow) private var openWindow
    /// Switches the window to the Providers tab (set by SettingsView).
    var openProviders: () -> Void = {}

    @State private var showHotkeyError = false
    @State private var hotkeyErrorMessage = ""
    @State private var hotkeyInput = ""
    @State private var secondaryHotkeyInput = ""

    var body: some View {
        DeskForm {
            if let warning = providerWarning {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(warning).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(L10n.t("Open Providers", "افتح المزوّدين")) { openProviders() }
                    }
                }
            }

            Section {
                LabeledContent(L10n.t("Dictation shortcut", "اختصار الإملاء")) {
                    HotkeyRecorderView(hotkeyString: $hotkeyInput, onLog: appState.appendLog)
                }
                LabeledContent {
                    HStack(spacing: 6) {
                        HotkeyRecorderView(hotkeyString: $secondaryHotkeyInput, onLog: appState.appendLog)
                        if !secondaryHotkeyInput.isEmpty {
                            Button {
                                secondaryHotkeyInput = ""
                                appState.settings.secondaryHotkey = ""
                                appState.saveSettings()
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.t("Disable the English shortcut", "تعطيل اختصار الإنجليزية"))
                            .accessibilityLabel(L10n.t("Disable the English shortcut", "تعطيل اختصار الإنجليزية"))
                        }
                    }
                } label: {
                    Text(L10n.t("English shortcut", "اختصار الإنجليزية"))
                    Text(
                        L10n.t(
                            "Dictates in English for that recording only. Your provider language stays the same.",
                            "يُملي بالإنجليزية لتلك التسجيلة فقط: لغة المزوّد المحفوظة لا تتغير."))
                }
                DeskPicker(L10n.t("Shortcut mode", "وضع الاختصار"), selection: saving(\.hotkeyMode)) {
                    ForEach(HotkeyMode.allCases, id: \.self) { Text($0.localizedName).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text(L10n.t("Keyboard shortcuts", "اختصارات لوحة المفاتيح"))
            }

            Section(L10n.t("Recording", "التسجيل")) {
                MicrophonePicker(appState: appState)
                Toggle(L10n.t("Show recording overlay", "إظهار شريط التسجيل"), isOn: saving(\.showRecordingOverlay))
                Toggle(isOn: autoStopEnabled) {
                    Text(L10n.t("Stop after silence", "إيقاف عند الصمت"))
                    if autoStopEnabled.wrappedValue {
                        Text(
                            L10n.t(
                                "Stops when you have been quiet for \(silenceSeconds) seconds",
                                "يتوقف بعد \(silenceSeconds) ثوانٍ من الصمت"))
                    }
                }
                if autoStopEnabled.wrappedValue {
                    Stepper(value: saving(\.silenceTimeoutSeconds), in: 1...30, step: 1) {
                        LabeledContent(
                            L10n.t("Silence length", "مدة الصمت"),
                            value: L10n.t("\(silenceSeconds) s", "\(silenceSeconds) ث"))
                    }
                }
                Toggle(
                    L10n.t("Lower other audio while recording", "خفض الأصوات الأخرى أثناء التسجيل"),
                    isOn: saving(\.muteAudioWhileRecording))
            }

            Section(L10n.t("After transcription", "بعد التفريغ")) {
                DeskPicker(L10n.t("When text is ready", "عند جاهزية النص"), selection: saving(\.afterTranscription)) {
                    Text(L10n.t("Paste into the active app", "لصق في التطبيق النشط")).tag(AfterTranscriptionAction.pasteViaCmdV)
                    Text(L10n.t("Copy to clipboard only", "نسخ إلى الحافظة فقط")).tag(AfterTranscriptionAction.copyToClipboard)
                }
                Toggle(L10n.t("Play sounds", "أصوات تنبيه"), isOn: saving(\.playSoundFeedback))
            }

            Section {
                DeskPicker(L10n.t("Keep recordings", "الاحتفاظ بالتسجيلات"), selection: saving(\.audioRetention)) {
                    ForEach(AudioRetention.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                DeskPicker(L10n.t("Storage limit", "حد التخزين"), selection: saving(\.storageLimit)) {
                    ForEach(StorageLimit.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            } header: {
                Text(L10n.t("Audio storage", "تخزين الصوت"))
            } footer: {
                FormFooter(
                    L10n.t(
                        "Cleanup runs at the next launch. Changing these never deletes audio right away.",
                        "يُطبَّق التنظيف عند التشغيل القادم: لا يُحذف الصوت فور تغيير الإعداد."))
            }

            Section(L10n.t("App", "التطبيق")) {
                DeskPicker(L10n.t("Interface language", "لغة الواجهة"), selection: saving(\.uiLanguage)) {
                    Text("English").tag("en")
                    Text("العربية").tag("ar")
                }
                .pickerStyle(.segmented)
                Toggle(
                    L10n.t("Open at login", "التشغيل عند الدخول"),
                    isOn: Binding(
                        get: { appState.settings.launchAtLogin },
                        set: { appState.setLaunchAtLogin($0) }
                    ))
                Toggle(isOn: saving(\.autoRetryEnabled)) {
                    Text(L10n.t("Retry when back online", "إعادة المحاولة عند عودة الاتصال"))
                    Text(
                        L10n.t(
                            "Retries a failed recording once when the connection returns. Otherwise it waits for you to tap Retry.",
                            "يعيد محاولة التسجيل الفاشل مرة واحدة عند عودة الاتصال، وإلا ينتظر حتى تضغط إعادة المحاولة."))
                }
            }

            Section(L10n.t("Permissions", "الأذونات")) {
                permissionRow(
                    title: L10n.t("Accessibility", "إمكانية الوصول"),
                    detail: L10n.t("Global shortcut and pasting", "الاختصار العام واللصق"),
                    icon: "accessibility", granted: PermissionService.isAccessibilityGranted)
                permissionRow(
                    title: L10n.t("Microphone", "الميكروفون"),
                    detail: L10n.t("Recording your voice", "التقاط صوتك"),
                    icon: "mic.fill", granted: PermissionService.isMicrophoneGranted)
                HStack {
                    Spacer()
                    Button(L10n.t("Open Permissions…", "فتح الأذونات…")) { openWindow(id: "permissions") }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .alert(L10n.t("Invalid Shortcut", "اختصار غير صالح"), isPresented: $showHotkeyError) {
            Button("OK") {}
        } message: {
            Text(hotkeyErrorMessage)
        }
        .onAppear {
            hotkeyInput = appState.settings.hotkey
            secondaryHotkeyInput = appState.settings.secondaryHotkey
        }
        // The recorder writes a validated combo on capture: persist it at once.
        .onChange(of: hotkeyInput) { commitPrimaryHotkey() }
        .onChange(of: secondaryHotkeyInput) { commitSecondaryHotkey() }
    }

    // MARK: - Rows

    private func permissionRow(title: String, detail: String, icon: String, granted: Bool) -> some View {
        LabeledContent {
            if granted {
                StatusChip(text: L10n.t("Granted", "ممنوح"), systemImage: "checkmark", color: .green)
            } else {
                StatusChip(text: L10n.t("Needed", "مطلوب"), systemImage: "exclamationmark", color: .orange)
            }
        } label: {
            Label {
                Text(title)
                Text(detail)
            } icon: {
                IconTile(systemName: icon, tint: granted ? .secondary : .orange, size: 24)
            }
        }
    }

    // MARK: - Bindings

    /// Binding that writes one setting and persists immediately.
    private func saving<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { appState.settings[keyPath: keyPath] },
            set: {
                appState.settings[keyPath: keyPath] = $0
                appState.saveSettings()
            }
        )
    }

    private var silenceSeconds: Int { Int(appState.settings.silenceTimeoutSeconds) }

    private var autoStopEnabled: Binding<Bool> {
        Binding(
            get: { appState.settings.silenceTimeoutSeconds > 0 },
            set: {
                appState.settings.silenceTimeoutSeconds = $0 ? 5 : 0
                appState.saveSettings()
            }
        )
    }

    // MARK: - Hotkey validation

    private func commitPrimaryHotkey() {
        let hotkey = hotkeyInput.trimmingCharacters(in: .whitespaces)
        guard !hotkey.isEmpty, hotkey != appState.settings.hotkey else { return }
        guard KeyCodeMapping.parse(hotkey) != nil else {
            hotkeyErrorMessage = L10n.t(
                "Invalid shortcut \"\(hotkey)\". Use e.g. F6 or Ctrl+Shift+R.",
                "الاختصار \"\(hotkey)\" غير صالح. جرّب مثلاً Ctrl+Cmd+G.")
            showHotkeyError = true
            hotkeyInput = appState.settings.hotkey
            return
        }
        appState.settings.hotkey = hotkey
        appState.saveSettings()
    }

    private func commitSecondaryHotkey() {
        let hotkey = secondaryHotkeyInput.trimmingCharacters(in: .whitespaces)
        guard hotkey != appState.settings.secondaryHotkey else { return }
        if !hotkey.isEmpty {
            guard KeyCodeMapping.parse(hotkey) != nil else {
                secondaryHotkeyInput = appState.settings.secondaryHotkey
                return
            }
            if hotkey == appState.settings.hotkey {
                hotkeyErrorMessage = L10n.t(
                    "The English shortcut must differ from the dictation shortcut.",
                    "اختصار الإنجليزية يجب أن يختلف عن اختصار الإملاء.")
                showHotkeyError = true
                secondaryHotkeyInput = appState.settings.secondaryHotkey
                return
            }
        }
        appState.settings.secondaryHotkey = hotkey
        appState.saveSettings()
    }

    // MARK: - Provider readiness

    /// Warning text when the active provider can't transcribe yet, else nil.
    /// Uses the static fileExists check: instantiating WhisperModelManager here
    /// would run its migration + directory scan on every body render (the pane
    /// re-renders at ~15 fps while recording, because audioLevel is @Published).
    private var providerWarning: String? {
        let descriptor = ProviderRegistry.shared.descriptor(for: appState.settings.activeProviderID)
        if descriptor.id == "local-whisper" {
            if WhisperModelManager.downloadedModelPath(for: appState.settings.localWhisper.selectedModelID) == nil {
                return L10n.t(
                    "Local Whisper has no downloaded model yet: dictation won't work until you download one.",
                    "ويسبر المحلي بلا موديل منزَّل: لن يعمل الإملاء حتى تنزّل واحداً.")
            }
        } else {
            let key = KeychainService.getAPIKey(for: descriptor.keychainAccount)
            if key == nil || key?.isEmpty == true {
                return L10n.t(
                    "\(descriptor.displayName) needs an API key: dictation won't work until you add one.",
                    "\(descriptor.displayName) يحتاج مفتاح API: لن يعمل الإملاء حتى تضيفه.")
            }
        }
        return nil
    }
}

/// Recording input device. "System Default" follows the Mac's Sound settings;
/// a saved device that is unplugged stays listed, disabled, as "Not connected".
private struct MicrophonePicker: View {
    @ObservedObject var appState: AppState

    var body: some View {
        DeskPicker(
            selection: Binding(
                get: { appState.settings.inputDeviceUID },
                set: { uid in appState.selectInputDevice(appState.inputDevices.first { $0.uid == uid }) }
            )
        ) {
            Text(defaultTitle).tag("")
            Divider()
            ForEach(appState.inputDevices) { device in
                Text(device.name).tag(device.uid)
            }
            if let missing = appState.disconnectedInputDeviceName {
                Text(L10n.t("\(missing) (Not connected)", "\(missing) (غير متصل)"))
                    .tag(appState.settings.inputDeviceUID)
                    .disabled(true)
            }
        } label: {
            Text(L10n.t("Microphone", "الميكروفون"))
            Text(
                L10n.t(
                    "System Default follows your Mac’s Sound settings.",
                    "الافتراضي يتبع إعدادات الصوت في الماك."))
        }
        .onAppear { appState.refreshInputDevices() }
    }

    private var defaultTitle: String {
        let base = L10n.t("System Default", "افتراضي النظام")
        guard let name = appState.defaultInputDeviceName else { return base }
        return "\(base) (\(name))"
    }
}
