import SwiftUI

/// Whether a provider can transcribe right now.
enum ProviderReadiness {
    case ready
    case needsKey
    case needsModel

    var label: String {
        switch self {
        case .ready: L10n.t("Ready", "جاهز")
        case .needsKey: L10n.t("Needs API key", "يحتاج مفتاح API")
        case .needsModel: L10n.t("No model downloaded", "لا يوجد موديل منزَّل")
        }
    }

    var color: Color {
        switch self {
        case .ready: .green
        case .needsKey, .needsModel: .orange
        }
    }

    /// Keychain / disk check. Not for SwiftUI bodies that re-render often.
    @MainActor
    static func check(_ descriptor: ProviderDescriptor, settings: AppSettings) -> ProviderReadiness {
        if descriptor.id == "local-whisper" {
            return WhisperModelManager.downloadedModelPath(for: settings.localWhisper.selectedModelID) == nil
                ? .needsModel : .ready
        }
        let key = KeychainService.getAPIKey(for: descriptor.keychainAccount)
        return (key?.isEmpty ?? true) ? .needsKey : .ready
    }
}

/// Providers: list on the leading side, the selected provider's settings on
/// the trailing side (Mail/Notes-style list-detail).
internal struct ProvidersPane: View {
    @ObservedObject var appState: AppState
    @State private var selectedID: String?
    /// Cached so the list doesn't hit the Keychain on every render (the pane
    /// re-renders ~15×/s while recording because audioLevel is @Published).
    @State private var readiness: [String: ProviderReadiness] = [:]

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selectedID) {
                    ForEach(ProviderRegistry.shared.all) { descriptor in
                        ProviderListRow(
                            descriptor: descriptor,
                            readiness: readiness[descriptor.id] ?? .ready,
                            isDefault: descriptor.id == appState.settings.activeProviderID
                        )
                        .tag(descriptor.id)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)

                ABComparisonSection(appState: appState)
            }
            .frame(width: 290)

            Divider()

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if selectedID == nil { selectedID = appState.settings.activeProviderID }
            #if DEBUG
                if let id = DebugFlags.provider { selectedID = id }  // visual checks only
            #endif
            refreshReadiness()
        }
    }

    @ViewBuilder
    private var detail: some View {
        let descriptor = ProviderRegistry.shared.descriptor(for: selectedID ?? appState.settings.activeProviderID)
        if descriptor.id == "local-whisper" {
            LocalWhisperDetail(appState: appState, onReadinessChange: refreshReadiness)
        } else {
            CloudProviderDetail(descriptor: descriptor, appState: appState, onReadinessChange: refreshReadiness)
                .id(descriptor.id)  // fresh key-field state per provider
        }
    }

    private func refreshReadiness() {
        var map: [String: ProviderReadiness] = [:]
        for descriptor in ProviderRegistry.shared.all {
            map[descriptor.id] = ProviderReadiness.check(descriptor, settings: appState.settings)
        }
        readiness = map
    }
}

private struct ProviderListRow: View {
    let descriptor: ProviderDescriptor
    let readiness: ProviderReadiness
    let isDefault: Bool

    var body: some View {
        HStack(spacing: 10) {
            ProviderLogo(providerID: descriptor.id, fallbackSymbol: descriptor.iconName)
            VStack(alignment: .leading, spacing: 1) {
                Text(descriptor.displayName).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(readiness.color).frame(width: 6, height: 6)
                    Text(readiness.label)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if isDefault {
                Text(L10n.t("Default", "الافتراضي"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.brand)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// Global A/B setting, shown under the provider list.
private struct ABComparisonSection: View {
    @ObservedObject var appState: AppState

    var body: some View {
        DeskForm {
            Section {
                Toggle(
                    isOn: Binding(
                        get: { appState.settings.abCompareEnabled },
                        set: {
                            appState.settings.abCompareEnabled = $0
                            appState.saveSettings()
                        }
                    )
                ) {
                    Text(L10n.t("Compare two providers", "قارن بين مزوّدين"))
                    Text(
                        L10n.t(
                            "Each recording goes to both; you pick the better text.",
                            "يُرسَل كل تسجيل لكليهما وتختار النص الأفضل."))
                }
                if appState.settings.abCompareEnabled {
                    DeskPicker(
                        L10n.t("Second provider", "المزوّد الثاني"),
                        selection: Binding(
                            get: { appState.settings.abSecondProviderID },
                            set: {
                                appState.settings.abSecondProviderID = $0
                                appState.saveSettings()
                            }
                        )
                    ) {
                        ForEach(
                            ProviderRegistry.shared.all.filter {
                                $0.id != appState.settings.activeProviderID && $0.id != "local-whisper"
                            }
                        ) { Text($0.displayName).tag($0.id) }
                    }
                    LabeledContent(L10n.t("Picks so far", "الاختيارات حتى الآن")) {
                        Label(appState.abWinsSummary, systemImage: "trophy")
                    }
                }
            } header: {
                Text(L10n.t("A/B comparison", "مقارنة A/B"))
            }
        }
        .scrollDisabled(true)
        .frame(height: appState.settings.abCompareEnabled ? 210 : 120)
    }
}

/// Icon, name, tagline and the default-provider control above a provider's settings.
struct ProviderDetailHeader: View {
    var providerID: String = ""
    let icon: String
    let title: String
    let tagline: String
    let isDefault: Bool
    let makeDefault: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ProviderLogo(providerID: providerID, fallbackSymbol: icon, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold))
                Text(tagline).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if isDefault {
                StatusChip(text: L10n.t("Default", "الافتراضي"), systemImage: "checkmark")
            } else {
                Button(L10n.t("Make Default", "اجعله الافتراضي"), action: makeDefault)
            }
        }
        .padding(.vertical, 4)
    }
}
