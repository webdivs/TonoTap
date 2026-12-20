import AppKit
import SwiftUI

struct LogPane: View {
    @ObservedObject var appState: AppState
    @State private var autoScroll = true
    @State private var confirmClear = false
    @State private var searchText = ""
    @State private var levelFilter: LogEntry.Level?
    @State private var newestFirst = false
    @State private var copiedAllFlash = false
    /// User-adjustable log text size; the old fixed `.caption` was too small.
    @AppStorage("log_font_size") private var logFontSize: Double = 13

    private static let minFontSize: Double = 11
    private static let maxFontSize: Double = 17

    // MARK: - Filtering

    private var displayedLog: [LogEntry] {
        var entries = appState.activityLog
        if let levelFilter {
            entries = entries.filter { $0.level == levelFilter }
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            entries = entries.filter { $0.message.localizedCaseInsensitiveContains(query) }
        }
        if newestFirst { entries.reverse() }
        return entries
    }

    private func count(for level: LogEntry.Level?) -> Int {
        guard let level else { return appState.activityLog.count }
        return appState.activityLog.filter { $0.level == level }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeader(title: SettingsTab.log.title) {
                DeskSearchField(text: $searchText, prompt: L10n.t("Search log", "ابحث في السجلّ"))
                HStack(spacing: 8) {
                    levelFilterMenu
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    sortButton
                    fontSizeControls
                    copyAllButton
                    exportButton
                    clearButton
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                DictateToolbarButton(appState: appState)
            }
            .deskHeaderPlacement()
            if appState.activityLog.isEmpty {
                emptyState
            } else if displayedLog.isEmpty {
                noMatchesState
            } else {
                logList
            }

            Divider()
            statusBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Toolbar

    private var levelFilterMenu: some View {
        Menu {
            Picker(L10n.t("Filter", "تصفية"), selection: $levelFilter) {
                Text("\(L10n.t("All Levels", "كل المستويات")) (\(count(for: nil)))")
                    .tag(LogEntry.Level?.none)
                ForEach([LogEntry.Level.info, .ok, .warn, .error], id: \.self) { level in
                    Text("\(level.rawValue) (\(count(for: level)))")
                        .tag(LogEntry.Level?.some(level))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(
                levelFilter?.rawValue ?? L10n.t("All levels", "كل المستويات"),
                systemImage: "line.3.horizontal.decrease")
        }
        .help(L10n.t("Filter entries by level", "تصفية السطور حسب المستوى"))
    }

    private var sortButton: some View {
        Button {
            newestFirst.toggle()
        } label: {
            Label(
                newestFirst ? L10n.t("Newest first", "الأحدث أولاً") : L10n.t("Oldest first", "الأقدم أولاً"),
                systemImage: newestFirst ? "arrow.down" : "arrow.up")
        }
        .help(L10n.t("Toggle sort order", "عكس ترتيب الفرز"))
    }

    private var fontSizeControls: some View {
        ControlGroup {
            Button {
                logFontSize = max(Self.minFontSize, logFontSize - 1)
            } label: {
                Label(L10n.t("Smaller text", "تصغير الخط"), systemImage: "textformat.size.smaller")
            }
            .disabled(logFontSize <= Self.minFontSize)
            Button {
                logFontSize = min(Self.maxFontSize, logFontSize + 1)
            } label: {
                Label(L10n.t("Larger text", "تكبير الخط"), systemImage: "textformat.size.larger")
            }
            .disabled(logFontSize >= Self.maxFontSize)
        }
        .fixedSize()
        .help(L10n.t("Text size", "حجم الخط"))
    }

    private var copyAllButton: some View {
        Button {
            copyToPasteboard(exportText)
            withAnimation { copiedAllFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                withAnimation { copiedAllFlash = false }
            }
        } label: {
            Label(L10n.t("Copy", "نسخ"), systemImage: copiedAllFlash ? "checkmark" : "doc.on.doc")
        }
        .disabled(displayedLog.isEmpty)
        .help(L10n.t("Copy visible entries", "نسخ السطور الظاهرة"))
    }

    private var exportButton: some View {
        Button {
            exportLog()
        } label: {
            Label(L10n.t("Export", "تصدير"), systemImage: "square.and.arrow.up")
        }
        .disabled(displayedLog.isEmpty)
        .help(L10n.t("Export visible entries to a file", "تصدير السطور الظاهرة إلى ملف"))
    }

    private var clearButton: some View {
        Button {
            confirmClear = true
        } label: {
            Label(L10n.t("Clear", "مسح"), systemImage: "trash")
        }
        .disabled(appState.activityLog.isEmpty)
        .help(L10n.t("Clear all log entries", "مسح كل سطور السجلّ"))
        .confirmationDialog(
            L10n.t("Clear all log entries?", "مسح كل سطور السجلّ؟"),
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button(L10n.t("Clear Log", "مسح السجلّ"), role: .destructive) {
                withAnimation { appState.clearLog() }
            }
        }
    }

    // MARK: - List

    private var logList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(displayedLog) { entry in
                        LogRow(entry: entry, fontSize: logFontSize)
                            .id(entry.id)
                    }
                }
                .padding(.vertical, 6)
                .deskPagePadding(rtl: L10n.isArabic, scrolls: true)
            }
            .onChange(of: appState.activityLog.count) { _, _ in
                guard autoScroll else { return }
                // Newest entries live at the top when sorting newest-first.
                let target = newestFirst ? displayedLog.first : displayedLog.last
                if let target {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(target.id, anchor: newestFirst ? .top : .bottom)
                    }
                }
            }
        }
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 8) {
            Text(statusText)
                .font(.caption)
                .foregroundStyle(Color.secondary)
            Spacer()
            Toggle(L10n.t("Auto-scroll", "تمرير تلقائي"), isOn: $autoScroll)
                .toggleStyle(.checkbox)
                .font(.caption)
                .controlSize(.small)
        }
        .deskPagePadding(rtl: L10n.isArabic)
        .padding(.vertical, 6)
        .background(Color(NSColor.windowBackgroundColor).opacity(0.9))
    }

    private var statusText: String {
        let total = appState.activityLog.count
        let shown = displayedLog.count
        if shown == total {
            return L10n.t("\(total) entries", "\(total) سطرًا")
        }
        return L10n.t("\(shown) of \(total) entries", "\(shown) من \(total) سطرًا")
    }

    // MARK: - Empty states

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.badge.microphone")
                .font(.system(size: 42))
                .foregroundStyle(.tertiary)
            Text(L10n.t("No Activity Yet", "لا نشاط بعد"))
                .font(.headline)
                .foregroundStyle(Color.secondary)
            Text(
                L10n.t(
                    "Press your dictation shortcut or the Dictate button.\nEvery step is logged here.",
                    "اضغط اختصار الإملاء أو زر إملاء.\nتُسجَّل كل خطوة هنا.")
            )
            .font(.callout)
            .foregroundStyle(Color.secondary.opacity(0.7))
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noMatchesState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 32))
                .foregroundStyle(Color.secondary.opacity(0.5))
            Text(L10n.t("No Matching Entries", "لا سطور مطابقة"))
                .font(.headline)
                .foregroundStyle(Color.secondary)
            Button(L10n.t("Clear Filters", "إزالة التصفية")) {
                searchText = ""
                levelFilter = nil
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Copy / Export

    private var exportText: String {
        displayedLog.map(Self.lineText).joined(separator: "\n")
    }

    static func lineText(_ entry: LogEntry) -> String {
        "[\(entry.timeString)] \(entry.level.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)) \(entry.message)"
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func exportLog() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        let stamp = Self.exportStampFormatter.string(from: Date())
        panel.nameFieldStringValue = "TonoTap-log-\(stamp).txt"
        let text = exportText
        panel.begin { [weak appState] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                appState?.appendLog("Log exported to \(url.path)", level: .ok)
            } catch {
                appState?.appendLog("Failed to export log: \(error.localizedDescription)", level: .error)
            }
        }
    }

    private static let exportStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()
}

// MARK: - Log Row

internal struct LogRow: View {
    let entry: LogEntry
    var fontSize: Double = 13
    @State private var isHovered = false
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(levelColor.opacity(0.8))
                .frame(width: 3)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.timeString)
                    .font(.system(size: fontSize - 2, design: .monospaced))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .frame(width: 86, alignment: .leading)

                Text(entry.level.rawValue)
                    .font(.system(size: fontSize - 3, design: .monospaced).weight(.bold))
                    .foregroundStyle(levelColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(levelColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    .frame(width: 56, alignment: .leading)

                Text(entry.message)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(Color.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if isHovered {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(LogPane.lineText(entry), forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: fontSize - 3))
                            .foregroundStyle(copied ? Color.green : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("Copy line", "نسخ السطر"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
        .background(isHovered ? levelColor.opacity(0.05) : Color.clear)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.1), value: isHovered)
        .contextMenu {
            Button(L10n.t("Copy Line", "نسخ السطر")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(LogPane.lineText(entry), forType: .string)
            }
            Button(L10n.t("Copy Message Only", "نسخ الرسالة فقط")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.message, forType: .string)
            }
        }
    }

    private var levelColor: Color {
        switch entry.level {
        case .info: return Color.secondary
        case .ok: return AppColors.brand
        case .warn: return Color.orange
        case .error: return Color.red
        }
    }
}
