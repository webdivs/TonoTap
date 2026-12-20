import SwiftUI

/// Settings for on-device WhisperKit (the Providers detail pane).
internal struct LocalWhisperDetail: View {
    @ObservedObject var appState: AppState
    var onReadinessChange: () -> Void = {}

    @StateObject private var modelManager = WhisperModelManager()
    @State private var initialPrompt = ""

    private let languages = ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"]
    private var selectedModelID: String { appState.settings.localWhisper.selectedModelID }
    private var isDefault: Bool { appState.settings.activeProviderID == "local-whisper" }

    var body: some View {
        DeskForm {
            Section {
                ProviderDetailHeader(
                    icon: "desktopcomputer",
                    title: L10n.t("Local Whisper", "ويسبر المحلي"),
                    tagline: L10n.t(
                        "On-device · No API key or internet needed after download",
                        "على الجهاز · لا يحتاج مفتاحاً ولا إنترنت بعد التنزيل"),
                    isDefault: isDefault
                ) {
                    appState.settings.activeProviderID = "local-whisper"
                    appState.saveSettings()
                }
            }

            Section {
                DeskPicker(
                    selection: Binding(
                        get: { appState.settings.localWhisper.selectedModelID },
                        set: {
                            appState.settings.localWhisper.selectedModelID = $0
                            appState.saveSettings()
                            onReadinessChange()
                        }
                    )
                ) {
                    ForEach(WhisperModelManager.availableModels) { model in
                        Text("\(model.displayName) · \(model.sizeLabel)\(model.isRecommended ? " ★" : "")").tag(model.id)
                    }
                } label: {
                    Text(L10n.t("Model", "الموديل"))
                    if let info = WhisperModelManager.availableModels.first(where: { $0.id == selectedModelID }) {
                        Text(
                            info.isRecommended
                                ? L10n.t("Recommended: fastest to load and run", "موصى به: الأسرع تحميلاً وتشغيلاً")
                                : info.arabicQuality)
                    }
                }
                downloadRow
                if let error = modelManager.downloadError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                DeskPicker(
                    L10n.t("Language", "اللغة"),
                    selection: Binding(
                        get: { appState.settings.localWhisper.language },
                        set: {
                            appState.settings.localWhisper.language = $0
                            appState.saveSettings()
                        }
                    )
                ) {
                    ForEach(languages, id: \.self) { Text($0) }
                }
            } header: {
                Text(L10n.t("Model", "الموديل"))
            }

            ModelComparisonSection(
                providerID: "local-whisper",
                models: WhisperModelManager.availableModels.map(\.id),
                selection: Binding(
                    get: { appState.settings.localWhisper.selectedModelID },
                    set: {
                        appState.settings.localWhisper.selectedModelID = $0
                        appState.saveSettings()
                        onReadinessChange()
                    }
                ),
                name: { id in
                    WhisperModelManager.availableModels.first { $0.id == id }
                        .map { "\($0.displayName) · \($0.sizeLabel)" } ?? id
                },
                hint: { id in WhisperModelManager.availableModels.first { $0.id == id }?.arabicQuality }
            )

            Section {
                InitialPromptEditor(
                    text: $initialPrompt,
                    onUpdate: { appState.settings.localWhisper.initialPrompt = initialPrompt },
                    onCommit: { appState.saveSettings() })
            }
        }
        .onAppear {
            initialPrompt = appState.settings.localWhisper.initialPrompt
            modelManager.refreshDownloadedModels()
        }
        .onChange(of: modelManager.downloadedModelIDs) { _, _ in
            if modelManager.downloadedModelIDs.contains(selectedModelID) {
                appState.appendLog("Local Whisper: model '\(selectedModelID)' downloaded successfully.", level: .ok)
            }
            onReadinessChange()
        }
    }

    @ViewBuilder
    private var downloadRow: some View {
        if modelManager.downloadedModelIDs.contains(selectedModelID) {
            LabeledContent {
                HStack(spacing: 10) {
                    if let bytes = modelManager.modelDiskSize(for: selectedModelID) {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    Button(L10n.t("Delete", "حذف"), role: .destructive) {
                        modelManager.deleteModel(selectedModelID)
                        appState.appendLog("Local Whisper: deleted model '\(selectedModelID)'.", level: .warn)
                    }
                }
            } label: {
                StatusChip(text: L10n.t("Downloaded", "منزَّل"), systemImage: "checkmark", color: .green)
            }
        } else if modelManager.isDownloading && modelManager.downloadingModelID == selectedModelID {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("Downloading \(selectedModelID)…", "جارٍ تنزيل \(selectedModelID)…"))
                ProgressView(value: modelManager.downloadProgress)
            }
        } else {
            HStack {
                StatusChip(text: L10n.t("Not downloaded", "غير منزَّل"), systemImage: "arrow.down", color: .orange)
                Spacer()
                Button {
                    appState.appendLog("Local Whisper: starting download of '\(selectedModelID)'…")
                    Task { await modelManager.downloadModel(selectedModelID) }
                } label: {
                    Label(L10n.t("Download Model", "تنزيل الموديل"), systemImage: "arrow.down.circle")
                }
                .appProminentButton()
                .disabled(modelManager.isDownloading)
            }
        }
    }
}
