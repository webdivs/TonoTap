import Foundation
import os.log

@MainActor
enum RetentionService {

    private static let logger = Logger(subsystem: "com.webdivs.TonoTap", category: "RetentionService")

    static func protectedAssetIDs(in items: [HistoryItem]) -> Set<UUID> {
        var ids = Set<UUID>()
        for item in items {
            guard let asset = item.audioAsset, asset.isPendingProtected else { continue }
            ids.insert(asset.id)
        }
        return ids
    }

    static func cleanupExpiredAssets(items: inout [HistoryItem], settings: AppSettings, store: AudioAssetStore) {
        let now = Date()
        for index in items.indices {
            guard let asset = items[index].audioAsset else { continue }
            if asset.isPendingProtected { continue }
            let expiration = asset.expiresAt ?? settings.audioExpirationDate(from: asset.createdAt)
            guard let expiration else { continue }
            if now >= expiration {
                if store.exists(asset) {
                    do {
                        try store.deleteAsset(asset)
                        logger.info("Expired audio deleted: \(asset.internalFileName, privacy: .public)")
                    } catch {
                        logger.error("Failed to delete expired audio \(asset.internalFileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
        }
    }

    private static func isSuccessful(_ item: HistoryItem) -> Bool {
        item.attempts.contains { $0.status == .success }
    }

    @discardableResult
    static func enforceStorageLimit(items: inout [HistoryItem], settings: AppSettings, store: AudioAssetStore) -> [UUID] {
        guard let limit = settings.storageLimitBytes() else { return [] }
        return enforceStorageLimit(items: &items, limitBytes: limit, store: store)
    }

    @discardableResult
    static func enforceStorageLimit(items: inout [HistoryItem], limitBytes: Int, store: AudioAssetStore) -> [UUID] {
        var trackedTotal = 0
        var sumActualTracked = 0
        for item in items {
            guard let asset = item.audioAsset, store.exists(asset) else { continue }
            let actual: Int
            if let attrs = try? FileManager.default.attributesOfItem(atPath: store.url(for: asset).path), let size = attrs[.size] as? Int {
                actual = size
            } else {
                actual = 0
            }
            sumActualTracked += actual
            if let byteSize = asset.byteSize {
                trackedTotal += byteSize
            } else {
                trackedTotal += actual
            }
        }
        let fsTotal = store.totalBytesUsed()
        let orphan = max(0, fsTotal - sumActualTracked)
        var total = trackedTotal + orphan
        if total <= limitBytes { return [] }
        let protected = protectedAssetIDs(in: items)
        let sorted = items.enumerated().sorted { lhs, rhs in
            let lSuccess = isSuccessful(lhs.element)
            let rSuccess = isSuccessful(rhs.element)
            if lSuccess != rSuccess {
                return lSuccess && !rSuccess
            }
            let a = lhs.element.audioAsset?.createdAt ?? lhs.element.createdAt
            let b = rhs.element.audioAsset?.createdAt ?? rhs.element.createdAt
            return a < b
        }
        var removed: [UUID] = []
        for (originalIndex, item) in sorted {
            if total <= limitBytes { break }
            guard let asset = item.audioAsset else { continue }
            if protected.contains(asset.id) { continue }
            if asset.isPendingProtected { continue }
            if !store.exists(asset) { continue }
            do {
                let fileSize: Int
                if let byteSize = asset.byteSize {
                    fileSize = byteSize
                } else {
                    let url = store.url(for: asset)
                    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                    fileSize = (attrs[.size] as? Int) ?? 0
                }
                try store.deleteAsset(asset)
                removed.append(item.id)
                total = max(0, total - fileSize)
                logger.info("Storage cleanup deleted: \(asset.internalFileName, privacy: .public) size \(fileSize)")
            } catch {
                logger.error("Failed to delete audio for storage limit \(asset.internalFileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            _ = originalIndex
        }
        if total > limitBytes {
            logger.warning("Storage still over limit after cleanup: used \(total) bytes, limit \(limitBytes) bytes, protected assets prevent further cleanup")
        }
        return removed
    }
}
