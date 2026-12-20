import AppKit
import SwiftUI

/// History: list of recordings grouped by day on the leading side, the
/// selected recording (player, transcript, attempts) on the trailing side.
struct HistoryPane: View {
    @ObservedObject var appState: AppState
    @State private var searchText = ""
    @State private var scope: Scope = .all
    @State private var selectedID: UUID?
    @State private var itemToDelete: HistoryItem?
    @State private var sheetItem: HistoryItem?
    @State private var sheetAttempt: TranscriptionAttempt?
    @State private var confirmClearAll = false

    enum Scope: CaseIterable {
        case all, microphone, files

        var title: String {
            switch self {
            case .all: L10n.t("All", "الكل")
            case .microphone: L10n.t("Microphone", "الميكروفون")
            case .files: L10n.t("Files", "الملفات")
            }
        }
    }

    private var filteredItems: [HistoryItem] {
        appState.transcriptionHistory.filter { item in
            switch scope {
            case .all: break
            case .microphone: if item.audioAsset?.source != .microphone { return false }
            case .files: if item.audioAsset?.source != .importedFile { return false }
            }
            guard !searchText.isEmpty else { return true }
            let text = item.authoritativeAttempt()?.authoritativeText ?? item.attempts.first?.authoritativeText ?? ""
            let name = item.audioAsset?.originalFileName ?? ""
            return text.localizedCaseInsensitiveContains(searchText) || name.localizedCaseInsensitiveContains(searchText)
        }
    }

    /// Day sections, newest first ("Today", "Yesterday", then dates).
    private var sections: [(title: String, items: [HistoryItem])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filteredItems) { calendar.startOfDay(for: $0.createdAt) }
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateStyle = .long
        return grouped.keys.sorted(by: >).map { day in
            let title: String
            if calendar.isDateInToday(day) { title = L10n.t("Today", "اليوم") } else if calendar.isDateInYesterday(day) { title = L10n.t("Yesterday", "أمس") } else { title = formatter.string(from: day) }
            return (title, grouped[day, default: []].sorted { $0.createdAt > $1.createdAt })
        }
    }

    private var selectedItem: HistoryItem? {
        guard let selectedID else { return nil }
        return appState.transcriptionHistory.first { $0.id == selectedID }
    }

    /// Recording list on the leading side, the selected recording on the trailing side.
    private var columns: some View {
        HStack(spacing: 0) {
            listColumn
                .frame(width: 330)
            Divider()
            Group {
                if let item = selectedItem {
                    HistoryDetailView(
                        appState: appState, item: item,
                        onReTranscribe: { attempt in
                            sheetItem = item
                            sheetAttempt = attempt
                        },
                        onDelete: { itemToDelete = item }
                    )
                    .id(item.id)
                } else {
                    placeholder(
                        systemImage: "text.bubble",
                        title: L10n.t("No recording selected", "لم يُختر تسجيل"),
                        message: L10n.t(
                            "Pick a recording to hear it, read it and manage its attempts.",
                            "اختر تسجيلاً لسماعه وقراءته وإدارة محاولاته."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var recordingsCount: String {
        let n = appState.transcriptionHistory.count
        return L10n.t(n == 1 ? "1 recording" : "\(n) recordings", "\(n) تسجيلًا")
    }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeader(title: SettingsTab.history.title, subtitle: recordingsCount) {
                DeskSearchField(
                    text: $searchText,
                    prompt: L10n.t("Search transcriptions", "ابحث في التفريغات"))
                Button(role: .destructive) {
                    confirmClearAll = true
                } label: {
                    Label(L10n.t("Clear History…", "مسح السجلّ…"), systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(L10n.t("Delete all recordings and their audio", "حذف كل التسجيلات وصوتها"))
                .disabled(appState.transcriptionHistory.isEmpty)
                DictateToolbarButton(appState: appState)
            }
            .deskHeaderPlacement()
            columns
                // The list and the detail already pad 12 and 20 on their outer edges.
                .deskPagePadding(rtl: L10n.isArabic, leadingInner: 12, trailingInner: 20)
        }
        .confirmationDialog(
            L10n.t("Delete all history?", "حذف كل السجلّ؟"),
            isPresented: $confirmClearAll, titleVisibility: .visible
        ) {
            Button(L10n.t("Delete All", "حذف الكل"), role: .destructive) {
                selectedID = nil
                appState.clearHistory()
            }
        } message: {
            Text(
                L10n.t(
                    "This deletes every transcript and all audio kept on this Mac. It can't be undone.",
                    "سيؤدي هذا إلى حذف كل التفريغات والصوت المحفوظ على هذا الجهاز. لا يمكن التراجع."))
        }
        .onAppear { if selectedID == nil { selectedID = filteredItems.first?.id } }
        .onChange(of: appState.transcriptionHistory.first?.id) { _, newest in
            // A new recording arrived: show it unless the user is looking at another one.
            if selectedID == nil || !appState.transcriptionHistory.contains(where: { $0.id == selectedID }) {
                selectedID = newest
            }
        }
        .alert(
            L10n.t("Delete this recording?", "حذف هذا التسجيل؟"),
            isPresented: Binding(get: { itemToDelete != nil }, set: { if !$0 { itemToDelete = nil } })
        ) {
            Button(L10n.t("Cancel", "إلغاء"), role: .cancel) { itemToDelete = nil }
            Button(L10n.t("Delete", "حذف"), role: .destructive) {
                if let item = itemToDelete {
                    if selectedID == item.id { selectedID = nil }
                    appState.deleteHistoryEntry(item)
                }
                itemToDelete = nil
            }
        } message: {
            Text(
                L10n.t(
                    "This deletes the audio and every attempt for this recording.",
                    "سيؤدي هذا إلى حذف الصوت وكل المحاولات لهذا التسجيل."))
        }
        .sheet(item: $sheetItem) { item in
            if let attempt = sheetAttempt {
                ReTranscribeSheet(item: item, sourceAttempt: attempt, appState: appState)
            }
        }
        .onChange(of: sheetItem) { _, new in if new == nil { sheetAttempt = nil } }
    }

    // MARK: - List

    private var listColumn: some View {
        VStack(spacing: 0) {
            Picker(L10n.t("Show", "إظهار"), selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if let error = appState.historyActionError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(error).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        appState.clearHistoryActionError()
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t("Dismiss", "إغلاق"))
                }
                .padding(10)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: AppMetrics.rowRadius))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            if filteredItems.isEmpty {
                placeholder(
                    systemImage: searchText.isEmpty ? "waveform" : "magnifyingglass",
                    title: searchText.isEmpty
                        ? L10n.t("No recordings yet", "لا تسجيلات بعد")
                        : L10n.t("No results", "لا نتائج"),
                    message: searchText.isEmpty
                        ? L10n.t(
                            "Press \(KeyCaps.compact(appState.settings.hotkey)) anywhere to dictate. Recordings appear here.",
                            "اضغط \(KeyCaps.compact(appState.settings.hotkey)) في أي مكان للإملاء. تظهر التسجيلات هنا.")
                        : L10n.t("Nothing matches \"\(searchText)\".", "لا شيء يطابق «\(searchText)».")
                )
            } else {
                List(selection: $selectedID) {
                    ForEach(sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.items) { item in
                                HistoryListRow(item: item, inFlight: appState.isHistoryItemInFlight(item.id))
                                    .tag(item.id)
                                    .contextMenu { contextMenu(for: item) }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for item: HistoryItem) -> some View {
        Button(L10n.t("Copy Text", "نسخ النص")) {
            if let text = TranscriptExporter.authoritativeText(for: item), !text.isEmpty {
                ClipboardService.setText(text)
            }
        }
        Button(L10n.t("Save Audio…", "حفظ الصوت…")) {
            HistoryAudioExporter.export(item, appState: appState)
        }
        .disabled(item.audioAsset == nil)
        Divider()
        Button(L10n.t("Delete…", "حذف…"), role: .destructive) { itemToDelete = item }
    }

    private func placeholder(systemImage: String, title: String, message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title).font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// One recording in the History list.
private struct HistoryListRow: View {
    let item: HistoryItem
    let inFlight: Bool

    private var attempt: TranscriptionAttempt? { item.authoritativeAttempt() ?? item.attempts.last }
    private var preview: String? { TranscriptExporter.authoritativeText(for: item) }
    private var isFile: Bool { item.audioAsset?.source == .importedFile }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            IconTile(systemName: isFile ? "doc.fill" : "mic.fill", size: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(item.createdAt, style: .time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let preview, !preview.isEmpty {
                    Text(preview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(TextDirection.isRightToLeft(preview) ? .trailing : .leading)
                        .frame(
                            maxWidth: .infinity,
                            alignment: TextDirection.isRightToLeft(preview) ? .trailing : .leading
                        )
                        .environment(\.layoutDirection, TextDirection.isRightToLeft(preview) ? .rightToLeft : .leftToRight)
                }
                statusLine
            }
        }
        .padding(.vertical, 4)
    }

    private var title: String {
        if let name = item.audioAsset?.originalFileName, !name.isEmpty { return name }
        return isFile ? L10n.t("Imported file", "ملف مستورد") : L10n.t("Microphone", "الميكروفون")
    }

    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: 6) {
            if inFlight || attempt?.status == .pending {
                ProgressView().controlSize(.mini)
                Text(L10n.t("Transcribing…", "جارٍ التفريغ…"))
            } else if attempt?.status == .failed {
                StatusChip(text: L10n.t("Failed", "فشل"), systemImage: "exclamationmark.triangle.fill", color: .red)
            } else if attempt?.status == .cancelled {
                Text(L10n.t("Cancelled", "أُلغي"))
            }
            Text(meta).lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var meta: String {
        var parts: [String] = []
        if let attempt {
            parts.append(ProviderRegistry.shared.descriptor(for: attempt.providerID).displayName)
        }
        if let duration = item.audioAsset?.durationSeconds {
            parts.append(duration < 60 ? String(format: "%.1f s", duration) : AudioPlaybackModel.format(duration))
        }
        if item.attempts.count > 1 {
            parts.append(L10n.t("\(item.attempts.count) attempts", "\(item.attempts.count) محاولات"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Copies a history recording to a location the user picks.
@MainActor
enum HistoryAudioExporter {
    static func export(_ item: HistoryItem, appState: AppState) {
        guard let sourceURL = appState.audioURL(for: item),
            FileManager.default.fileExists(atPath: sourceURL.path)
        else {
            appState.appendLog("Audio file missing for history item \(item.id)", level: .error)
            appState.historyActionError = L10n.t(
                "The audio for this recording is no longer on disk.",
                "لم يعد صوت هذا التسجيل موجوداً على القرص.")
            return
        }
        NSApp.activate()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = L10n.t("Save Recording", "حفظ التسجيل")
        panel.nameFieldStringValue = "recording_\(Int(item.createdAt.timeIntervalSince1970)).wav"
        let finish: (NSApplication.ModalResponse) -> Void = { result in
            guard result == .OK, let target = panel.url else { return }
            do {
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.copyItem(at: sourceURL, to: target)
                appState.appendLog("Exported audio: \(target.lastPathComponent)", level: .ok)
            } catch {
                appState.appendLog("Failed to export audio: \(error.localizedDescription)", level: .error)
                appState.historyActionError = L10n.t("Couldn't save the audio: ", "تعذّر حفظ الصوت: ") + error.localizedDescription
            }
        }
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue == "settings" }) {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }
}
