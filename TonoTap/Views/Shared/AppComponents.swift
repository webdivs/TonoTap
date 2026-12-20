import SwiftUI

// Small building blocks shared by the main window, menus and panels.

/// Rounded square holding an SF Symbol: provider logos, file icons.
struct IconTile: View {
    let systemName: String
    var tint: Color = AppColors.brand
    var size: CGFloat = 28
    var filled = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(filled ? Color.white : tint)
            .frame(width: size, height: size)
            .background(
                filled ? tint : tint.opacity(0.13),
                in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// Capsule label for states: "Default", "Failed", "Key works".
struct StatusChip: View {
    let text: String
    var systemImage: String?
    var color: Color = AppColors.brand

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 10, weight: .bold))
            }
            Text(text).font(.caption.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(color.opacity(0.13), in: Capsule())
        .fixedSize()
    }
}

/// Keyboard shortcut shown as key caps: "Ctrl+Cmd+G" → ⌃ ⌘ G.
struct KeyCaps: View {
    let combo: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(Self.symbols(for: combo).enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 12))
                    .frame(minWidth: 20, minHeight: 20)
                    .padding(.horizontal, 4)
                    .background(
                        Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel(combo)
    }

    /// Maps the stored "Ctrl+Cmd+G" form to the glyphs macOS menus use.
    static func symbols(for combo: String) -> [String] {
        let map = [
            "ctrl": "⌃", "control": "⌃", "cmd": "⌘", "command": "⌘",
            "alt": "⌥", "option": "⌥", "opt": "⌥", "shift": "⇧", "fn": "fn",
        ]
        return combo.split(separator: "+").map { part in
            let key = part.trimmingCharacters(in: .whitespaces)
            return map[key.lowercased()] ?? key.uppercased()
        }
    }

    /// Glyph string for menus and compact labels: "⌃⌘G".
    static func compact(_ combo: String) -> String {
        symbols(for: combo).joined()
    }
}

/// Coloured dot + text for the pipeline state.
struct PipelineStatusLabel: View {
    let state: PipelineState

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }

    var title: String {
        switch state {
        case .idle: L10n.t("Ready", "جاهز")
        case .recording: L10n.t("Recording", "يسجّل")
        case .processing: L10n.t("Transcribing", "يفرّغ النص")
        case .error: L10n.t("Error", "خطأ")
        }
    }

    var color: Color {
        switch state {
        case .idle: .green
        case .recording: .red
        case .processing: .orange
        case .error: .red
        }
    }
}

/// The window's primary action: start / stop dictation. Lives in the toolbar.
struct DictateToolbarButton: View {
    @ObservedObject var appState: AppState

    private var isRecording: Bool {
        if case .recording = appState.pipelineState { return true }
        return false
    }

    private var isBusy: Bool {
        if case .processing = appState.pipelineState { return true }
        return appState.isLocalModelLoading
    }

    var body: some View {
        Button {
            if isRecording { appState.manualStopDictation() } else if !isBusy { appState.manualStartDictation() }
        } label: {
            HStack(spacing: 6) {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                }
                Text(title)
                if !isRecording && !isBusy {
                    Text(KeyCaps.compact(appState.settings.hotkey))
                        .font(.caption)
                        .opacity(0.75)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .appProminentButton()
        .tint(isRecording ? .red : AppColors.brand)
        .disabled(isBusy)
        .help(L10n.t("Start or stop dictation", "بدء الإملاء أو إيقافه"))
    }

    private var title: String {
        if isRecording { return L10n.t("Stop", "إيقاف") }
        if appState.isLocalModelLoading { return L10n.t("Loading…", "جارٍ التحميل…") }
        if isBusy { return L10n.t("Transcribing…", "يفرّغ…") }
        return L10n.t("Dictate", "إملاء")
    }
}

/// Section footer text for grouped forms, aligned to the leading edge.
struct FormFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
