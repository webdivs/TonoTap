import Foundation

@MainActor
protocol AudioAssetStoreProtocol: Sendable {
    func exists(_ asset: AudioAsset) -> Bool
    func url(for asset: AudioAsset) -> URL
}

extension AudioAssetStore: AudioAssetStoreProtocol {}
