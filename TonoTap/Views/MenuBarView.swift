import AppKit
import SwiftUI

/// The menu bar extra's menu. HIG: a menu bar extra shows a menu, not a
/// popover: quick actions here, everything else in the main window.
struct MenuBarView: View {
    @ObservedObject var appState: AppState
    @Environment(\.openWindow) private var openWindow

    private var isIdle: Bool {
        if case .idle = appState.pipelineState { return true }
        if case .error = appState.pipelineState { return true }
        return false
    }

    private var isRecording: Bool {
        if case .recording = appState.pipelineState { return true }
        return false
    }

    private var shortcut: String { KeyCaps.compact(appState.settings.hotkey) }

    var body: some View {
        Text(statusLine)
        Text(detailLine)

        Divider()

        if isRecording {
            Button(L10n.t("Stop and Transcribe", "إيقاف وتفريغ") + "   " + shortcut) {
                appState.manualStopDictation()
            }
        } else {
            Button(L10n.t("Start Dictating", "ابدأ الإملاء") + "   " + shortcut) {
                appState.manualStartDictation()
            }
            .disabled(!isIdle || appState.isLocalModelLoading)
        }

        Divider()

        Picker(L10n.t("Language", "اللغة"), selection: languageBinding) {
            Text(L10n.t("Arabic", "العربية")).tag(Optional("ar"))
            Text(L10n.t("English", "الإنجليزية")).tag(Optional("en"))
        }
        .disabled(!isIdle)

        Picker(L10n.t("Provider", "المزوّد"), selection: providerBinding) {
            ForEach(ProviderRegistry.shared.all) { Text($0.displayName).tag($0.id) }
        }
        .disabled(!isIdle)

        Menu(L10n.t("Microphone", "الميكروفون")) {
            Picker(
                L10n.t("Input device", "جهاز الإدخال"),
                selection: Binding(
                    get: { appState.settings.inputDeviceUID },
                    set: { uid in appState.selectInputDevice(appState.inputDevices.first { $0.uid == uid }) }
                )
            ) {
                Text(microphoneDefaultTitle).tag("")
                ForEach(appState.inputDevices) { Text($0.name).tag($0.uid) }
                if let missing = appState.disconnectedInputDeviceName {
                    Text(L10n.t("\(missing) (Not connected)", "\(missing) (غير متصل)"))
                        .tag(appState.settings.inputDeviceUID)
                        .disabled(true)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button(L10n.t("Sound Settings…", "إعدادات الصوت…")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .disabled(!isIdle)

        Picker(L10n.t("Post-Processing", "المعالجة"), selection: modeBinding) {
            ForEach(PostProcessingMode.allCases, id: \.self) { Text($0.localizedName).tag($0) }
        }

        Toggle(
            L10n.t("Listen for Shortcut", "الاستماع للاختصار") + " (\(shortcut))",
            isOn: $appState.isDictationEnabled)

        if !appState.transcriptionHistory.isEmpty {
            Divider()
            Section(L10n.t("Recent: click to copy", "الأحدث: انقر للنسخ")) {
                ForEach(appState.transcriptionHistory.prefix(3)) { item in
                    if let text = TranscriptExporter.authoritativeText(for: item), !text.isEmpty {
                        Button(Self.menuTitle(for: text)) { ClipboardService.setText(text) }
                    }
                }
            }
        }

        if let profile = appState.lastVoiceProfile, !profile.isEmpty {
            Menu(L10n.t("Voice Profile", "بصمة الصوت")) {
                voiceProfileRows(profile)
            }
        }

        Divider()

        Button(L10n.t("Open TonoTap", "فتح TonoTap")) { openMainWindow() }
            .keyboardShortcut("o")
        if !PermissionService.allPermissionsGranted {
            Button(L10n.t("Grant Permissions…", "منح الأذونات…")) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "permissions")
            }
        }

        Divider()

        Button(L10n.t("Quit TonoTap", "إنهاء TonoTap")) {
            appState.isDictationEnabled = false
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    // MARK: - Status

    private var statusLine: String {
        switch appState.pipelineState {
        case .idle:
            return appState.isLocalModelLoading
                ? L10n.t("Loading local model…", "جارٍ تحميل الموديل المحلي…")
                : L10n.t("Ready", "جاهز")
        case .recording: return L10n.t("Recording…", "يسجّل…")
        case .processing: return L10n.t("Transcribing…", "يفرّغ النص…")
        case .error: return L10n.t("Last recording failed: see History", "فشل التسجيل الأخير: راجع السجلّ")
        }
    }

    private var detailLine: String {
        let settings = appState.settings
        let provider = ProviderRegistry.shared.descriptor(for: settings.activeProviderID).displayName
        var parts = [provider, AppSettings.languageDisplay(settings.activeLanguage)]
        if let latency = appState.lastLatency {
            parts.append(
                L10n.t(
                    "last \(String(format: "%.1f", latency.totalSeconds)) s",
                    "آخرها \(String(format: "%.1f", latency.totalSeconds)) ث"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Bindings

    private var languageBinding: Binding<String?> {
        Binding(
            get: { appState.settings.activeLanguageBase },
            set: { base in
                guard let base, isIdle else { return }
                appState.settings.setDictationLanguage(base, forProvider: appState.settings.activeProviderID)
                appState.saveSettings()
            }
        )
    }

    private var providerBinding: Binding<String> {
        Binding(
            get: { appState.settings.activeProviderID },
            set: { id in
                guard isIdle else { return }
                appState.settings.activeProviderID = id
                appState.saveSettings()
            }
        )
    }

    private var modeBinding: Binding<PostProcessingMode> {
        Binding(
            get: { appState.settings.postProcessing.mode },
            set: {
                appState.settings.postProcessing.mode = $0
                appState.saveSettings()
            }
        )
    }

    // MARK: - Helpers

    @ViewBuilder
    private func voiceProfileRows(_ profile: VoiceProfile) -> some View {
        let rows: [(String, [VoiceProfile.ClassLabel])] = [
            (L10n.t("Age", "العمر"), profile.age),
            (L10n.t("Accent", "اللهجة"), profile.accent),
            (L10n.t("Emotion", "الانفعال"), profile.emotion),
            (L10n.t("Style", "الأسلوب"), profile.vocalStyle),
            (L10n.t("Pitch", "طبقة الصوت"), profile.pitch),
        ]
        ForEach(rows.filter { !$0.1.isEmpty }, id: \.0) { title, labels in
            if let top = labels.first {
                Text("\(title): \(top.label) \(Int((top.confidence * 100).rounded()))%")
            }
        }
    }

    private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "settings")
        DispatchQueue.main.async {
            NSApp.windows.first { $0.identifier?.rawValue == "settings" }?.makeKeyAndOrderFront(nil)
        }
    }

    /// One line, at most ~48 characters, for a menu item title.
    static func menuTitle(for text: String) -> String {
        let oneLine = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return oneLine.count > 48 ? String(oneLine.prefix(47)) + "…" : oneLine
    }

    private var microphoneDefaultTitle: String {
        let base = L10n.t("System Default", "افتراضي النظام")
        guard let name = appState.defaultInputDeviceName else { return base }
        return "\(base) (\(name))"
    }
}
