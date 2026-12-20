import Foundation

struct FilePreview: Sendable, Equatable {
    let fileName: String
    let format: String
    let durationSeconds: TimeInterval?
    let byteSize: Int
    let fileURL: URL
}

enum TranscribeFileProgressState: Sendable, Equatable {
    case idle
    case normalizing
    case preparing
    case transcribing
    case cancelling
    case done
    case failed(String)
    case cancelled

    var isBusy: Bool {
        switch self {
        case .normalizing, .preparing, .transcribing, .cancelling: return true
        default: return false
        }
    }
}

struct FileInspectionResult: Sendable {
    let duration: TimeInterval?
    let byteSize: Int
    let format: String
    let fileName: String
    let fileURL: URL
}

@MainActor
final class TranscribeFileViewModel: ObservableObject {
    @Published var selectedProviderID: String
    @Published var selectedModel: String
    @Published var selectedLanguage: String
    @Published var providerOptions: [String: String]
    @Published var applyTextProcessing: Bool = false
    @Published var preview: FilePreview?
    @Published var progress: TranscribeFileProgressState = .idle
    @Published var resultText: String?
    @Published var errorMessage: String?
    @Published var warningMessage: String?
    @Published var geminiSettings: GeminiProviderSettings

    var onLog: ((String, LogEntry.Level) -> Void)?

    private var fileInspector: @Sendable (URL) async throws -> FileInspectionResult
    private var keyProvider: (String) -> String?
    private var modelAvailabilityChecker: @MainActor (String, String) -> Bool
    private var inspectionGeneration: UInt64 = 0

    init(
        settings: AppSettings = AppSettings(),
        preview: FilePreview? = nil,
        fileInspector: (@Sendable (URL) async throws -> FileInspectionResult)? = nil,
        probeDuration: @escaping (URL) throws -> TimeInterval = { try AudioNormalizer.probeDurationSeconds(fileAt: $0) },
        keyProvider: @escaping (String) -> String? = { KeychainService.getAPIKey(for: $0) },
        modelAvailabilityChecker: (@MainActor @Sendable (String, String) -> Bool)? = nil,
        onLog: ((String, LogEntry.Level) -> Void)? = nil
    ) {
        if let checker = modelAvailabilityChecker {
            self.modelAvailabilityChecker = checker
        } else {
            self.modelAvailabilityChecker = { providerID, model in
                if providerID == "local-whisper" {
                    return WhisperModelManager.downloadedModelPath(for: model) != nil
                }
                return true
            }
        }
        let pid = settings.activeProviderID
        self.selectedProviderID = pid
        self.selectedModel = settings.model(forProvider: pid)
        self.selectedLanguage = settings.language(forProvider: pid)
        self.geminiSettings = settings.gemini
        if pid == "google-gemini" {
            self.providerOptions = settings.gemini.toProviderOptions()
        } else {
            self.providerOptions = [:]
        }
        self.preview = preview
        self.keyProvider = keyProvider
        self.onLog = onLog
        if let inspector = fileInspector {
            self.fileInspector = inspector
        } else {
            let capturedProbe = probeDuration
            self.fileInspector = { url in
                try await Task.detached(priority: .userInitiated) {
                    let ext = url.pathExtension
                    try AudioNormalizer.validateExtension(ext)
                    var byteSize = 0
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attrs[.size] as? NSNumber {
                        byteSize = size.intValue
                    } else if let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
                        byteSize = size
                    }
                    let duration = try capturedProbe(url)
                    let format = ext.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    let normalizedFormat = format.hasPrefix(".") ? String(format.dropFirst()) : format
                    return FileInspectionResult(duration: duration, byteSize: byteSize, format: normalizedFormat, fileName: url.lastPathComponent, fileURL: url)
                }.value
            }
        }
    }

    init(
        providerID: String,
        model: String? = nil,
        language: String? = nil,
        fileInspector: (@Sendable (URL) async throws -> FileInspectionResult)? = nil,
        probeDuration: @escaping (URL) throws -> TimeInterval = { try AudioNormalizer.probeDurationSeconds(fileAt: $0) },
        keyProvider: @escaping (String) -> String? = { KeychainService.getAPIKey(for: $0) },
        modelAvailabilityChecker: (@MainActor @Sendable (String, String) -> Bool)? = nil,
        onLog: ((String, LogEntry.Level) -> Void)? = nil
    ) {
        self.selectedProviderID = providerID
        let descriptor = ProviderRegistry.shared.descriptor(for: providerID)
        self.selectedModel = model ?? descriptor.defaultModel
        self.selectedLanguage = language ?? descriptor.defaultLanguage
        let gemini = GeminiProviderSettings()
        self.geminiSettings = gemini
        if providerID == "google-gemini" {
            self.providerOptions = gemini.toProviderOptions()
        } else {
            self.providerOptions = [:]
        }
        self.keyProvider = keyProvider
        if let checker = modelAvailabilityChecker {
            self.modelAvailabilityChecker = checker
        } else {
            self.modelAvailabilityChecker = { _, _ in true }
        }
        self.onLog = onLog
        if let inspector = fileInspector {
            self.fileInspector = inspector
        } else {
            let capturedProbe = probeDuration
            self.fileInspector = { url in
                try await Task.detached(priority: .userInitiated) {
                    let ext = url.pathExtension
                    try AudioNormalizer.validateExtension(ext)
                    var byteSize = 0
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attrs[.size] as? NSNumber {
                        byteSize = size.intValue
                    } else if let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
                        byteSize = size
                    }
                    let duration = try capturedProbe(url)
                    let format = ext.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    let normalizedFormat = format.hasPrefix(".") ? String(format.dropFirst()) : format
                    return FileInspectionResult(duration: duration, byteSize: byteSize, format: normalizedFormat, fileName: url.lastPathComponent, fileURL: url)
                }.value
            }
        }
    }

    func optionsForProvider(_ providerID: String) -> [String: String] {
        if providerID == "google-gemini" {
            return geminiSettings.toProviderOptions()
        }
        if providerID == selectedProviderID {
            return providerOptions
        }
        return [:]
    }

    func compatibleProviders(forDuration duration: TimeInterval) -> [ProviderDescriptor] {
        ProviderRegistry.shared.all.filter { descriptor in
            let opts = optionsForProvider(descriptor.id)
            if case .ok = descriptor.validate(requestSeconds: duration, options: opts) {
                return true
            }
            return false
        }
    }

    func incompatibilityReason(for providerID: String, duration: TimeInterval) -> String? {
        let descriptor = ProviderRegistry.shared.descriptor(for: providerID)
        let opts = optionsForProvider(providerID)
        let result = descriptor.validate(requestSeconds: duration, options: opts)
        if case .incompatible(let reason) = result {
            return reason
        }
        return nil
    }

    func availabilityReason(for providerID: String) -> String? {
        let descriptor = ProviderRegistry.shared.descriptor(for: providerID)
        if descriptor.id == "local-whisper" {
            let modelToCheck = providerID == selectedProviderID ? selectedModel : descriptor.defaultModel
            if !modelAvailabilityChecker(providerID, modelToCheck) {
                return L10n.t("Local model not downloaded: download in Providers.", "النموذج المحلي غير منزّل: نزّله من المزوّدين.")
            }
            return nil
        }
        if descriptor.keychainAccount.isEmpty { return nil }
        if keyProvider(descriptor.keychainAccount) == nil {
            return L10n.t("Missing API key: set in Providers → ", "مفتاح API مفقود: اضبطه في المزوّدون ← ") + descriptor.displayName + "."
        }
        return nil
    }

    func handleDrop(urls: [URL]) async {
        guard let first = urls.first else { return }
        if urls.count > 1 {
            let msg = L10n.t("Only one file at a time: processing ", "ملف واحد فقط في كل مرة: تتم معالجة ") + first.lastPathComponent + L10n.t(", ignoring ", "، وتجاهل ") + "\(urls.count - 1)" + L10n.t(" extra file(s).", " ملف إضافي.")
            warningMessage = msg
            onLog?(msg, .warn)
        } else {
            warningMessage = nil
        }
        await startInspection(url: first)
    }

    func handleSelectedFile(url: URL) async {
        warningMessage = nil
        await startInspection(url: url)
    }

    private func startInspection(url: URL) async {
        inspectionGeneration &+= 1
        let gen = inspectionGeneration
        progress = .preparing
        preview = nil
        errorMessage = nil
        await performInspection(url: url, generation: gen)
    }

    private func performInspection(url: URL, generation: UInt64) async {
        do {
            let result = try await fileInspector(url)
            guard generation == inspectionGeneration else { return }
            preview = FilePreview(fileName: result.fileName, format: result.format, durationSeconds: result.duration, byteSize: result.byteSize, fileURL: result.fileURL)
            errorMessage = nil
            progress = .idle
        } catch {
            guard generation == inspectionGeneration else { return }
            let msg = error.localizedDescription
            errorMessage = msg
            preview = nil
            progress = .failed(msg)
            onLog?(msg, .error)
        }
    }

    func setGeminiMode(_ mode: GeminiMode) {
        geminiSettings.setMode(mode)
        providerOptions = geminiSettings.toProviderOptions()
    }

    func setGeminiLanguage(_ language: String) {
        geminiSettings.language = language
        selectedLanguage = language
        providerOptions = geminiSettings.toProviderOptions()
    }

    func setGeminiVocabulary(from text: String) {
        let parsed = text.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        geminiSettings.customVocabulary = parsed
        providerOptions = geminiSettings.toProviderOptions()
    }

    func setGeminiDiarization(_ enabled: Bool) {
        guard geminiSettings.mode == .verbatim else { return }
        geminiSettings.enableDiarization = enabled
        providerOptions = geminiSettings.toProviderOptions()
    }

    func setGeminiTimestamps(_ enabled: Bool) {
        guard geminiSettings.mode == .verbatim else { return }
        geminiSettings.enableTimestamps = enabled
        providerOptions = geminiSettings.toProviderOptions()
    }

    func currentJobSnapshot() -> (providerID: String, model: String, language: String, options: [String: String], applyTextProcessing: Bool) {
        let opts: [String: String]
        if selectedProviderID == "google-gemini" {
            opts = geminiSettings.toProviderOptions()
        } else {
            opts = providerOptions
        }
        return (selectedProviderID, selectedModel, selectedLanguage, opts, applyTextProcessing)
    }

    func selectProvider(_ providerID: String) {
        selectedProviderID = providerID
        let descriptor = ProviderRegistry.shared.descriptor(for: providerID)
        if providerID == "google-gemini" {
            selectedModel = GeminiMicrophoneModel.recordedModelID
            selectedLanguage = geminiSettings.language
            providerOptions = geminiSettings.toProviderOptions()
        } else {
            selectedModel = descriptor.defaultModel
            selectedLanguage = descriptor.defaultLanguage
            providerOptions = [:]
        }
    }
}
