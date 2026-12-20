import Foundation

@MainActor
final class AudioAssetStore {

    static let shared = AudioAssetStore()

    private let overrideDirectory: URL?

    init(recordingsDirectory: URL? = nil) {
        self.overrideDirectory = recordingsDirectory
    }

    private var recordingsDir: URL {
        if let overrideDirectory { return overrideDirectory }
        return AppPaths.supportDirectory.appendingPathComponent("Recordings")
    }

    private func isValidFileName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        if trimmed == "." || trimmed == ".." { return false }
        if trimmed.contains("/") || trimmed.contains("\\") { return false }
        if trimmed.hasPrefix("/") { return false }
        let last = (trimmed as NSString).lastPathComponent
        if last != trimmed { return false }
        return true
    }

    private var invalidNameError: NSError {
        NSError(domain: "AudioAssetStore", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid audio file name"])
    }

    func url(for asset: AudioAsset) -> URL {
        if isValidFileName(asset.internalFileName) {
            let trimmed = asset.internalFileName.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = recordingsDir.appendingPathComponent(trimmed)
            let stdDir = recordingsDir.standardized.path
            let stdUrl = url.standardized.path
            if stdUrl.hasPrefix(stdDir) {
                return url
            }
        }
        return recordingsDir.appendingPathComponent("_invalid_\(asset.id.uuidString).wav")
    }

    func exists(_ asset: AudioAsset) -> Bool {
        guard isValidFileName(asset.internalFileName) else { return false }
        let url = self.url(for: asset)
        return FileManager.default.fileExists(atPath: url.path)
    }

    func totalBytesUsed() -> Int {
        guard let contents = try? FileManager.default.contentsOfDirectory(at: recordingsDir, includingPropertiesForKeys: [.fileSizeKey], options: []) else {
            return 0
        }
        var total = 0
        for url in contents {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += size
            }
        }
        return total
    }

    func saveWAVData(_ data: Data, originalFileName: String?, source: AudioSource) throws -> AudioAsset {
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let fileName = "rec_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6)).wav"
        let url = recordingsDir.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return AudioAsset(
            id: UUID(),
            source: source,
            internalFileName: fileName,
            originalFileName: originalFileName,
            durationSeconds: nil,
            byteSize: data.count,
            createdAt: Date(),
            expiresAt: nil,
            isPendingProtected: false
        )
    }

    /// Saves an imported audio file after normalizing it to the canonical
    /// 16 kHz mono 16-bit PCM WAV expected by every provider.
    ///
    /// Why a separate `fileAt:` entry point instead of normalizing inside
    /// `saveWAVData(_:originalFileName:source:)`:
    /// - `saveWAVData` takes raw `Data` without a file extension, so it cannot
    ///   validate `supportedExtensions` or distinguish unsupported vs corrupt files.
    /// - Microphone recordings are already canonical (AudioRecorder produces
    ///   16 kHz mono 16-bit WAV); re-normalizing them would be wasteful and lossy.
    /// - Imported files need extension-aware validation and AVFoundation decode
    ///   which is async and must not block the MainActor. Making `saveWAVData`
    ///   async would churn every microphone call-site. A dedicated async method
    ///   keeps the microphone path synchronous and cheap.
    func saveImportedAudio(fileAt url: URL) async throws -> AudioAsset {
        let normalized = try await AudioNormalizer.normalize(fileAt: url)
        let duration = AudioNormalizer.durationSeconds(forWAVData: normalized)
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let fileName = "rec_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6)).wav"
        let dest = recordingsDir.appendingPathComponent(fileName)
        try normalized.write(to: dest, options: .atomic)
        return AudioAsset(
            id: UUID(),
            source: .importedFile,
            internalFileName: fileName,
            originalFileName: url.lastPathComponent,
            durationSeconds: duration,
            byteSize: normalized.count,
            createdAt: Date(),
            expiresAt: nil,
            isPendingProtected: false
        )
    }

    func loadWAVData(for asset: AudioAsset) throws -> Data {
        guard isValidFileName(asset.internalFileName) else {
            throw NSError(domain: "AudioAssetStore", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid audio file name: \(asset.internalFileName)"])
        }
        let url = self.url(for: asset)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NSError(domain: "AudioAssetStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Audio file not found: \(asset.internalFileName)"])
        }
        return try Data(contentsOf: url)
    }

    func exportAsset(_ asset: AudioAsset, to destination: URL) throws {
        guard isValidFileName(asset.internalFileName) else {
            throw NSError(domain: "AudioAssetStore", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid audio file name: \(asset.internalFileName)"])
        }
        let src = url(for: asset)
        guard FileManager.default.fileExists(atPath: src.path) else {
            throw NSError(domain: "AudioAssetStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Audio file not found: \(asset.internalFileName)"])
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: src, to: destination)
    }

    func deleteAsset(_ asset: AudioAsset) throws {
        guard isValidFileName(asset.internalFileName) else {
            throw NSError(domain: "AudioAssetStore", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid audio file name: \(asset.internalFileName)"])
        }
        let url = self.url(for: asset)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
