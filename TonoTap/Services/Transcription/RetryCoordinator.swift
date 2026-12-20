import Foundation
import os.log

@MainActor
final class RetryCoordinator {

    struct PendingRecord: Codable, Sendable, Equatable {
        let job: TranscriptionJob
        let audioAsset: AudioAsset
        var retryConsumed: Bool
        let failureReason: String?

        init(job: TranscriptionJob, audioAsset: AudioAsset, retryConsumed: Bool = false, failureReason: String? = nil) {
            self.job = job
            self.audioAsset = audioAsset
            self.retryConsumed = retryConsumed
            self.failureReason = failureReason
        }

        enum CodingKeys: String, CodingKey {
            case job, audioAsset, retryConsumed, failureReason
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            job = try container.decode(TranscriptionJob.self, forKey: .job)
            audioAsset = try container.decode(AudioAsset.self, forKey: .audioAsset)
            retryConsumed = try container.decodeIfPresent(Bool.self, forKey: .retryConsumed) ?? false
            failureReason = try container.decodeIfPresent(String.self, forKey: .failureReason)
        }
    }

    private static let logger = Logger(subsystem: "com.webdivs.TonoTap", category: "RetryCoordinator")

    private var pending: [UUID: PendingRecord] = [:]
    private var inFlightJobs: Set<UUID> = []
    private let storageURL: URL
    private let engineRunner: @MainActor @Sendable (TranscriptionJob, Data) async -> JobResult?
    private let audioLoader: @MainActor @Sendable (AudioAsset) async throws -> Data
    private let onLog: @MainActor @Sendable (String, LogEntry.Level) -> Void

    var isAutoRetryEnabled: Bool

    private func snapshotKey(for job: TranscriptionJob) -> String {
        let opts = job.providerOptions.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        return "\(job.audioAssetID.uuidString)|\(job.providerID)|\(job.modelName)|\(job.languageCode)|\(opts)|\(job.applyTextProcessing)"
    }

    static var defaultStorageURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("pending_jobs.json")
    }

    init(
        storageURL: URL? = nil,
        isAutoRetryEnabled: Bool = false,
        engineRunner: @MainActor @Sendable @escaping (TranscriptionJob, Data) async -> JobResult? = { _, _ in nil },
        audioLoader: @MainActor @Sendable @escaping (AudioAsset) async throws -> Data = { asset in
            try await MainActor.run { try AudioAssetStore.shared.loadWAVData(for: asset) }
        },
        onLog: @MainActor @Sendable @escaping (String, LogEntry.Level) -> Void = { _, _ in }
    ) {
        self.storageURL = storageURL ?? Self.defaultStorageURL
        self.isAutoRetryEnabled = isAutoRetryEnabled
        self.engineRunner = engineRunner
        self.audioLoader = audioLoader
        self.onLog = onLog
        loadFromDisk()
    }

    func pendingJobIDs() -> [UUID] {
        Array(pending.keys)
    }

    func pendingRecords() -> [PendingRecord] {
        Array(pending.values)
    }

    func clearPending(jobID: UUID) {
        pending.removeValue(forKey: jobID)
        saveToDisk()
    }

    func clearPending(exactMatchFor job: TranscriptionJob) {
        let key = snapshotKey(for: job)
        let keysToRemove = pending.filter { snapshotKey(for: $0.value.job) == key }.map { $0.key }
        if keysToRemove.isEmpty {
            return
        }
        for k in keysToRemove { pending.removeValue(forKey: k) }
        saveToDisk()
    }

    func registerFailedJob(_ job: TranscriptionJob, error: Error, audioAsset: AudioAsset) {
        guard TransientErrorClassifier.isTransient(error) else {
            Self.logger.info("Not registering permanent failure for auto-retry: \(TransientErrorClassifier.failureReason(for: error), privacy: .public)")
            return
        }
        let reason = TransientErrorClassifier.failureReason(for: error)
        let record = PendingRecord(job: job, audioAsset: audioAsset, retryConsumed: false, failureReason: reason)
        pending[job.id] = record
        saveToDisk()
        Task { await onLog("Pending: tap Retry to send (\(reason))", .warn) }
    }

    func retry(jobID: UUID) async -> JobResult? {
        guard !inFlightJobs.contains(jobID) else { return nil }
        guard let record = pending[jobID] else { return nil }
        inFlightJobs.insert(jobID)
        defer { inFlightJobs.remove(jobID) }
        let audioAsset = record.audioAsset
        let job = record.job
        let data: Data
        do {
            data = try await audioLoader(audioAsset)
        } catch {
            await onLog("Audio unavailable: cannot retry: \(error.localizedDescription)", .warn)
            pending.removeValue(forKey: jobID)
            saveToDisk()
            return nil
        }
        guard let result = await engineRunner(job, data) else {
            await onLog("Retry failed: engine unavailable", .error)
            return nil
        }
        guard pending[jobID] != nil else {
            return result
        }
        if result.attempt.status == .success {
            pending.removeValue(forKey: jobID)
            saveToDisk()
        } else {
            let err = NSError(domain: "RetryCoordinator", code: 0, userInfo: [NSLocalizedDescriptionKey: result.attempt.failureReason ?? "unknown"])
            if TransientErrorClassifier.isTransient(err) || isTransientReason(result.attempt.failureReason) {
                var updated = record
                updated.retryConsumed = true
                pending[jobID] = updated
                saveToDisk()
            } else {
                pending.removeValue(forKey: jobID)
                saveToDisk()
            }
        }
        return result
    }

    func retryIfTransient(jobID: UUID) async -> JobResult? {
        guard let record = pending[jobID] else { return nil }
        if record.retryConsumed { return nil }
        let reason = record.failureReason ?? ""
        let fakeError = NSError(domain: "RetryCoordinator", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
        if !TransientErrorClassifier.isTransient(fakeError) && !isTransientReason(reason) {
            return nil
        }
        return await retry(jobID: jobID)
    }

    func handleConnectivityRestored() async {
        if !isAutoRetryEnabled {
            if !pending.isEmpty {
                let count = pending.count
                await onLog("Pending (\(count)): tap Retry to send. Auto Retry is off.", .info)
            }
            return
        }
        let candidates = pending.values.filter { !$0.retryConsumed }
        if candidates.isEmpty { return }
        for record in candidates {
            let jobID = record.job.id
            guard !inFlightJobs.contains(jobID) else { continue }
            let reason = record.failureReason ?? ""
            let fakeError = NSError(domain: "RetryCoordinator", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
            guard TransientErrorClassifier.isTransient(fakeError) || isTransientReason(reason) else { continue }
            inFlightJobs.insert(jobID)
            defer { inFlightJobs.remove(jobID) }
            let audioAsset = record.audioAsset
            let data: Data
            do {
                data = try await audioLoader(audioAsset)
            } catch {
                await onLog("Audio unavailable: cannot auto-retry: \(error.localizedDescription)", .warn)
                pending.removeValue(forKey: jobID)
                saveToDisk()
                continue
            }
            if let result = await engineRunner(record.job, data) {
                guard pending[jobID] != nil else { continue }
                if result.attempt.status == .success {
                    pending.removeValue(forKey: jobID)
                    saveToDisk()
                } else {
                    let errReason = result.attempt.failureReason ?? ""
                    let err = NSError(domain: "RetryCoordinator", code: 0, userInfo: [NSLocalizedDescriptionKey: errReason])
                    if TransientErrorClassifier.isTransient(err) || isTransientReason(errReason) {
                        var updated = record
                        updated.retryConsumed = true
                        pending[jobID] = updated
                        saveToDisk()
                    } else {
                        pending.removeValue(forKey: jobID)
                        saveToDisk()
                    }
                }
            } else {
                guard pending[jobID] != nil else { continue }
                var updated = record
                updated.retryConsumed = true
                pending[jobID] = updated
                saveToDisk()
            }
        }
    }

    private func isTransientReason(_ reason: String?) -> Bool {
        guard let reason, !reason.isEmpty else { return false }
        let fake = NSError(domain: "RetryCoordinator", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
        return TransientErrorClassifier.isTransient(fake)
    }

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        let data: Data
        do {
            data = try Data(contentsOf: storageURL)
        } catch {
            Self.logger.warning("Unreadable pending_jobs.json, ignoring: \(error.localizedDescription, privacy: .public)")
            Task { await onLog("Pending jobs file is unreadable: history preserved, pending queue reset.", .warn) }
            pending = [:]
            return
        }
        if data.isEmpty { return }
        do {
            let decoded = try JSONDecoder().decode([PendingRecord].self, from: data)
            var dict: [UUID: PendingRecord] = [:]
            for rec in decoded {
                dict[rec.job.id] = rec
            }
            pending = dict
        } catch {
            Self.logger.warning("Corrupt pending_jobs.json, ignoring: \(error.localizedDescription, privacy: .public)")
            Task { await onLog("Pending jobs file is corrupt: history preserved, pending queue reset.", .warn) }
            pending = [:]
        }
    }

    private func saveToDisk() {
        let dir = storageURL.deletingLastPathComponent()
        #if DEBUG
            if DebugFlags.readOnly { return }
        #endif
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            Task { await onLog("Failed to create pending jobs dir: \(error.localizedDescription)", .error) }
            return
        }
        let records = Array(pending.values)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(records)
            let tmp = storageURL.appendingPathExtension("tmp")
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: storageURL.path) {
                _ = try FileManager.default.replaceItem(at: storageURL, withItemAt: tmp, backupItemName: nil, options: [], resultingItemURL: nil)
            } else {
                try FileManager.default.moveItem(at: tmp, to: storageURL)
            }
            try? FileManager.default.removeItem(at: tmp)
        } catch {
            try? FileManager.default.removeItem(at: storageURL.appendingPathExtension("tmp"))
            Self.logger.error("Failed to save pending jobs: \(error.localizedDescription, privacy: .public)")
            Task { await onLog("Failed to save pending jobs: \(error.localizedDescription)", .error) }
        }
    }
}
