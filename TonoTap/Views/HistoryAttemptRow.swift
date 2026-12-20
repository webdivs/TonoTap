import SwiftUI

/// One transcription attempt of a History recording.
struct HistoryAttemptRow: View {
    @ObservedObject var appState: AppState
    let item: HistoryItem
    let attempt: TranscriptionAttempt
    let isAudioAvailable: Bool
    let showsOfflineFallback: Bool
    var isInFlight: Bool = false
    var onReTranscribe: () -> Void

    private var isAuthoritative: Bool { attempt.id == item.authoritativeAttemptID }
    private var text: String { attempt.authoritativeText ?? attempt.rawText ?? "" }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            statusIcon.frame(width: 18).padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(providerName).font(.body.weight(.medium))
                    Spacer(minLength: 4)
                    Text(attempt.createdAt, style: .time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if attempt.status == .failed, let failure = attempt.failureReason {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !isAuthoritative, !text.isEmpty {
                    let rtl = TextDirection.isRightToLeft(text)
                    Text(text)
                        .font(.callout)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .multilineTextAlignment(rtl ? .trailing : .leading)
                        .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                }
                actions.padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var providerName: String {
        ProviderRegistry.shared.descriptor(for: attempt.providerID).displayName
    }

    private var details: String {
        var parts = [ModelCatalog.displayName(for: attempt.modelName), attempt.languageCode]
        if let mode = attempt.providerOptions["mode"] { parts.append(mode.capitalized) }
        if attempt.providerOptions["enableDiarization"] == "true" { parts.append(L10n.t("Speaker labels", "تحديد المتحدثين")) }
        if attempt.providerOptions["enableTimestamps"] == "true" { parts.append(L10n.t("Timestamps", "طوابع زمنية")) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch attempt.status {
        case .success:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .accessibilityLabel(L10n.t("Succeeded", "نجح"))
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                .accessibilityLabel(L10n.t("Failed", "فشل"))
        case .pending:
            ProgressView().controlSize(.small)
                .accessibilityLabel(L10n.t("Transcribing", "جارٍ التفريغ"))
        case .cancelled:
            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                .accessibilityLabel(L10n.t("Cancelled", "أُلغي"))
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if isAuthoritative && attempt.status == .success {
                StatusChip(text: L10n.t("In use", "المعتمد"), systemImage: "checkmark")
            } else if attempt.status == .success {
                Button(L10n.t("Use This", "استخدم هذا")) {
                    appState.setAuthoritativeResult(historyID: item.id, attemptID: attempt.id)
                }
                .disabled(isInFlight)
            }
            if attempt.status == .failed {
                Button {
                    Task { await appState.retryFailedAttempt(historyID: item.id, attemptID: attempt.id) }
                } label: {
                    Label(L10n.t("Retry", "إعادة المحاولة"), systemImage: "arrow.clockwise")
                }
                .appProminentButton()
                .disabled(!isAudioAvailable || isInFlight)
                .help(isAudioAvailable ? "" : L10n.t("Audio unavailable", "الصوت غير متاح"))
            }
            if showsOfflineFallback {
                Button {
                    Task { await appState.transcribeOfflineWithWhisperKit(historyID: item.id) }
                } label: {
                    Label(L10n.t("Transcribe Offline", "فرّغ دون اتصال"), systemImage: "desktopcomputer")
                }
                .help(L10n.t("Use the downloaded local model", "استخدم النموذج المحلي المنزّل"))
                .disabled(!isAudioAvailable || isInFlight)
            }
            if !text.isEmpty {
                Button {
                    ClipboardService.setText(text)
                } label: {
                    Label(L10n.t("Copy", "نسخ"), systemImage: "doc.on.doc")
                }
            }
            Spacer()
        }
        .controlSize(.small)
    }
}
