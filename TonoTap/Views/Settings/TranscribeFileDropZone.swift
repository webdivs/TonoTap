import SwiftUI
import UniformTypeIdentifiers

enum DropURLCollector {
    static func collectOrdered(urlsByIndex: [URL?]) -> [URL] {
        urlsByIndex.compactMap { $0 }
    }
}

struct TranscribeFileDropZone: View {
    @Binding var isTargeted: Bool
    var onDropURLs: ([URL]) -> Void
    var onChooseFile: () -> Void

    private var borderColor: Color {
        isTargeted ? AppColors.brand : Color.secondary.opacity(0.2)
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform.badge.plus")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(AppColors.brand)
                .accessibilityHidden(true)

            Text(L10n.t("Drop an audio file here", "أفلت ملفاً صوتياً هنا"))
                .font(.headline)

            Text(L10n.t("WAV, MP3, M4A, AAC or AIFF", "WAV أو MP3 أو M4A أو AAC أو AIFF"))
                .font(.callout)
                .foregroundStyle(.secondary)

            Button(action: onChooseFile) {
                Text(L10n.t("Choose File…", "اختيار ملف…"))
            }
            .appGlassButton()
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(
            isTargeted ? AppColors.brandTint : Color.clear,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor, style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: isTargeted ? [] : [6, 4]))
        )
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            let count = providers.count
            var slots = [URL?](repeating: nil, count: count)
            let lock = NSLock()
            let group = DispatchGroup()
            for (index, provider) in providers.enumerated() {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    var url: URL?
                    if let data = item as? Data, let u = URL(dataRepresentation: data, relativeTo: nil) {
                        url = u
                    } else if let u = item as? URL {
                        url = u
                    } else if let str = item as? String, let u = URL(string: str) {
                        url = u
                    }
                    if let url {
                        lock.lock()
                        slots[index] = url
                        lock.unlock()
                    }
                }
            }
            group.notify(queue: .main) {
                let ordered = DropURLCollector.collectOrdered(urlsByIndex: slots)
                if !ordered.isEmpty {
                    onDropURLs(ordered)
                }
            }
            return true
        }
        .accessibilityLabel(L10n.t("Audio file drop zone", "منطقة إفلات الملف الصوتي"))
    }
}
