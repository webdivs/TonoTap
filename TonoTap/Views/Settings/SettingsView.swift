import SwiftUI

// MARK: - Root window: sidebar + detail + toolbar

struct SettingsView: View {
    @ObservedObject var appState: AppState
    @State private var selectedTab: SettingsTab = SettingsView.initialTab

    var body: some View {
        GeometryReader { geo in
            let rail = geo.size.width < AppMetrics.railBelowWidth
            HStack(spacing: 0) {
                DeskSidebar(appState: appState, selection: $selectedTab, rail: rail)
                panel
                    .padding(.vertical, 6)
                    .padding(.trailing, 6)
            }
        }
        .background(AppColors.canvas)
        .ignoresSafeArea()
        .tint(AppColors.brand)
        .frame(minWidth: AppMetrics.windowMinWidth, minHeight: AppMetrics.windowMinHeight)
        .environment(\.layoutDirection, L10n.layoutDirection)
        .environment(\.locale, L10n.locale)
        #if DEBUG
            .onAppear(perform: applyDebugWindowSize)
        #endif
    }

    #if DEBUG
        /// Visual checks only: TONOTAP_DEBUG_WINDOW=900x600 resizes the main window.
        private func applyDebugWindowSize() {
            let parts = (DebugFlags.window ?? "").split(separator: "x").compactMap { Double($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "settings" }) else { return }
                if parts.count == 2 { window.setContentSize(NSSize(width: parts[0], height: parts[1])) }
                if let path = DebugFlags.snapshotPath {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        DebugFlags.snapshotAndQuit(window, to: path)
                    }
                }
            }
        }
    #endif

    private var panel: some View {
        VStack(spacing: 0) {
            // History and Activity Log draw their own header (search + actions).
            if selectedTab != .history && selectedTab != .log {
                DeskHeader(title: selectedTab.title, subtitle: subtitle) {
                    DictateToolbarButton(appState: appState)
                }
                .deskHeaderPlacement()
            }
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppColors.panel, in: RoundedRectangle(cornerRadius: AppMetrics.panelRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppMetrics.panelRadius, style: .continuous)
                .stroke(AppColors.line, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: AppMetrics.panelRadius, style: .continuous))
    }

    /// The basis line under each page title (owner kept it, 2026-12-17).
    private var subtitle: String? {
        switch selectedTab {
        case .transcribeFile:
            return L10n.t(
                "One file at a time. The result is saved to History.",
                "ملف واحد في كل مرة. تُحفظ النتيجة في السجلّ.")
        case .providers:
            let name = ProviderRegistry.shared.descriptor(for: appState.settings.activeProviderID).displayName
            return L10n.t("Default: \(name)", "الافتراضي: \(name)")
        default:
            return nil
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selectedTab {
        case .transcribeFile: TranscribeFilePane(appState: appState)
        case .history: HistoryPane(appState: appState)
        case .general:
            GeneralSettingsPane(
                appState: appState,
                openProviders: { selectedTab = .providers })
        case .providers: ProvidersPane(appState: appState)
        case .processing: ProcessingPane(appState: appState)
        case .log: LogPane(appState: appState)
        }
    }

    /// DEBUG only: open on a given page for visual checks (TONOTAP_DEBUG_TAB=providers).
    private static var initialTab: SettingsTab {
        #if DEBUG
            if let raw = DebugFlags.tab, let tab = SettingsTab(rawValue: raw) {
                return tab
            }
        #endif
        return .history
    }
}

internal enum SettingsTab: String, CaseIterable {
    case transcribeFile, history, general, providers, processing, log

    /// Sidebar groups: what you made, how the app behaves, diagnostics.
    enum Section: CaseIterable {
        case library, settings, diagnostics

        var title: String {
            switch self {
            case .library: L10n.t("Library", "المكتبة")
            case .settings: L10n.t("Settings", "الإعدادات")
            case .diagnostics: L10n.t("Diagnostics", "التشخيص")
            }
        }

        var tabs: [SettingsTab] {
            switch self {
            case .library: [.history, .transcribeFile]
            case .settings: [.general, .providers, .processing]
            case .diagnostics: [.log]
            }
        }
    }

    var title: String {
        switch self {
        case .transcribeFile: L10n.t("Transcribe File", "تفريغ ملف")
        case .history: L10n.t("History", "السجلّ")
        case .general: L10n.t("General", "عام")
        case .providers: L10n.t("Providers", "المزوّدون")
        case .processing: L10n.t("Processing", "المعالجة")
        case .log: L10n.t("Activity Log", "سجلّ النشاط")
        }
    }

    var icon: String {
        switch self {
        case .transcribeFile: "waveform.badge.plus"
        case .history: "clock.arrow.circlepath"
        case .general: "gearshape"
        case .providers: "cpu"
        case .processing: "wand.and.stars"
        case .log: "list.bullet.rectangle"
        }
    }
}
