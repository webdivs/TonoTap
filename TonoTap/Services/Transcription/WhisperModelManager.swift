import Foundation
import WhisperKit

/// Manages WhisperKit model lifecycle: listing, downloading, and deleting on-device models.
@MainActor
final class WhisperModelManager: ObservableObject {

    // MARK: - Model Catalog

    struct ModelInfo: Identifiable, Sendable {
        /// Short key stored in AppSettings (e.g. "large-v3-v20240930-turbo")
        let id: String
        /// Exact variant ID passed to WhisperKit.download and used as the on-disk folder name
        let variantID: String
        let displayName: String
        let sizeLabel: String
        let arabicQuality: String
        var isRecommended: Bool = false
    }

    static let availableModels: [ModelInfo] = [
        // ── Fastest on GPU (cpuAndGPU mode): benchmarked on M3 Pro ──────────
        ModelInfo(
            id: "large-v3-v20240930-turbo",
            variantID: "openai_whisper-large-v3-v20240930_turbo",
            displayName: "Large V3 Turbo (Sep 2024)",
            sizeLabel: "~800 MB",
            arabicQuality: "Best for Arabic · ~3s load · ~1.2s warm inference",
            isRecommended: true
        ),
        ModelInfo(
            id: "large-v3-v20240930-turbo-632mb",
            variantID: "openai_whisper-large-v3-v20240930_turbo_632MB",
            displayName: "Large V3 Turbo 632MB (Sep 2024)",
            sizeLabel: "632 MB",
            arabicQuality: "Arabic & Egyptian dialect · quantized · ~7s load · ~2s warm"
        ),
        // ── Full-precision large ─────────────────────────────────────────────
        ModelInfo(
            id: "large-v3-v20240930",
            variantID: "openai_whisper-large-v3-v20240930",
            displayName: "Large V3 (Sep 2024)",
            sizeLabel: "~1.5 GB",
            arabicQuality: "Maximum accuracy · slower inference"
        ),
        ModelInfo(
            id: "large-v3-v20240930-626mb",
            variantID: "openai_whisper-large-v3-v20240930_626MB",
            displayName: "Large V3 626MB (Sep 2024)",
            sizeLabel: "626 MB",
            arabicQuality: "Maximum accuracy · quantized"
        ),
        // ── Distil-Whisper ───────────────────────────────────────────────────
        ModelInfo(
            id: "distil-large-v3",
            variantID: "distil-whisper_distil-large-v3",
            displayName: "Distil-Large V3",
            sizeLabel: "~600 MB",
            arabicQuality: "Good: faster, smaller than large-v3"
        ),
        // ── Standard OpenAI models ───────────────────────────────────────────
        ModelInfo(
            id: "large-v3-turbo",
            variantID: "openai_whisper-large-v3_turbo",
            displayName: "Large V3 Turbo",
            sizeLabel: "~800 MB",
            arabicQuality: "Excellent Arabic support"
        ),
        ModelInfo(
            id: "large-v3",
            variantID: "openai_whisper-large-v3",
            displayName: "Large V3",
            sizeLabel: "~1.5 GB",
            arabicQuality: "Strong accuracy, slowest"
        ),
        ModelInfo(
            id: "small",
            variantID: "openai_whisper-small",
            displayName: "Small",
            sizeLabel: "~150 MB",
            arabicQuality: "Good: fast download"
        ),
        ModelInfo(
            id: "base",
            variantID: "openai_whisper-base",
            displayName: "Base",
            sizeLabel: "~75 MB",
            arabicQuality: "Fair: quick testing"
        ),
        ModelInfo(
            id: "tiny",
            variantID: "openai_whisper-tiny",
            displayName: "Tiny",
            sizeLabel: "~40 MB",
            arabicQuality: "Low: pipeline testing only"
        ),
    ]

    /// The actual directory where WhisperKit.download stores models:
    /// {downloadBase}/models/argmaxinc/whisperkit-coreml/
    private var whisperKitCacheDirectory: URL {
        Self.cacheDirectory(under: modelsDirectory)
    }

    // MARK: - Static path helpers (no instance needed)

    /// Base WhisperModels directory under Application Support.
    static var defaultModelsDirectory: URL {
        AppPaths.realSupportDirectory.appendingPathComponent("WhisperModels", isDirectory: true)
    }

    static func cacheDirectory(under base: URL) -> URL {
        base
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)
    }

    /// Lightweight downloaded-model check (one fileExists): safe to call from
    /// SwiftUI body without paying the manager's init (a directory scan).
    static func downloadedModelPath(for modelID: String) -> String? {
        guard let info = availableModels.first(where: { $0.id == modelID }) else { return nil }
        let path = cacheDirectory(under: defaultModelsDirectory)
            .appendingPathComponent(info.variantID)
        return FileManager.default.fileExists(atPath: path.path) ? path.path : nil
    }

    // MARK: - Published State

    @Published var downloadedModelIDs: Set<String> = []
    @Published var downloadProgress: Double = 0
    @Published var isDownloading = false
    @Published var downloadingModelID: String?
    @Published var downloadError: String?

    // MARK: - Storage

    let modelsDirectory: URL

    init() {
        self.modelsDirectory = Self.defaultModelsDirectory
        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        refreshDownloadedModels()
    }

    // MARK: - Public API

    /// Scans the WhisperKit cache directory and updates `downloadedModelIDs`.
    func refreshDownloadedModels() {
        guard
            let contents = try? FileManager.default.contentsOfDirectory(
                at: whisperKitCacheDirectory, includingPropertiesForKeys: [.isDirectoryKey]
            )
        else {
            downloadedModelIDs = []
            return
        }

        let folderNames = Set(contents.map { $0.lastPathComponent })
        var found: Set<String> = []
        for model in Self.availableModels {
            if folderNames.contains(model.variantID) {
                found.insert(model.id)
            }
        }
        downloadedModelIDs = found
    }

    /// Downloads a model via WhisperKit's built-in downloader with progress reporting.
    func downloadModel(_ modelID: String) async {
        guard !isDownloading,
            let info = Self.availableModels.first(where: { $0.id == modelID })
        else { return }

        isDownloading = true
        downloadingModelID = modelID
        downloadProgress = 0
        downloadError = nil

        do {
            _ = try await WhisperKit.download(
                variant: info.variantID,
                downloadBase: modelsDirectory
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.downloadProgress = progress.fractionCompleted
                }
            }
            refreshDownloadedModels()
        } catch {
            downloadError = "Download failed: \(error.localizedDescription)"
        }

        isDownloading = false
        downloadingModelID = nil
    }

    /// Deletes a downloaded model from disk.
    func deleteModel(_ modelID: String) {
        guard let info = Self.availableModels.first(where: { $0.id == modelID }) else { return }
        let path = whisperKitCacheDirectory.appendingPathComponent(info.variantID)
        try? FileManager.default.removeItem(at: path)
        refreshDownloadedModels()
    }

    /// Returns the local folder path for a downloaded model, or nil if not downloaded.
    func modelPath(for modelID: String) -> String? {
        guard let info = Self.availableModels.first(where: { $0.id == modelID }) else { return nil }
        let path = whisperKitCacheDirectory.appendingPathComponent(info.variantID)
        return FileManager.default.fileExists(atPath: path.path) ? path.path : nil
    }

    /// Returns the on-disk size of a downloaded model in bytes, or nil if not downloaded.
    func modelDiskSize(for modelID: String) -> Int64? {
        guard let path = modelPath(for: modelID) else { return nil }
        return directorySize(at: URL(fileURLWithPath: path))
    }

    // MARK: - Private

    private func directorySize(at url: URL) -> Int64 {
        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        var total: Int64 = 0
        while let fileURL = enumerator?.nextObject() as? URL {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
