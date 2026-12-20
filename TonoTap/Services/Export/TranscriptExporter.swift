import AppKit
import Foundation
import UniformTypeIdentifiers

enum ExportFormat: String, Sendable, Equatable {
    case txt
    case markdown
    case srt
    case vtt
}

enum TranscriptExporter {

    static func authoritativeText(for item: HistoryItem) -> String? {
        guard let attempt = item.authoritativeAttempt() else { return nil }
        return authoritativeText(for: attempt)
    }

    static func authoritativeText(for attempt: TranscriptionAttempt) -> String? {
        if let auth = attempt.authoritativeText, !auth.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return auth
        }
        if let raw = attempt.rawText, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return raw
        }
        return nil
    }

    static func authoritativeAttempt(for item: HistoryItem) -> TranscriptionAttempt? {
        item.authoritativeAttempt()
    }

    static func canExportTXT(for item: HistoryItem) -> Bool {
        guard let text = authoritativeText(for: item) else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func canExportTXT(for attempt: TranscriptionAttempt) -> Bool {
        guard let text = authoritativeText(for: attempt) else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func canExportSubtitles(for attempt: TranscriptionAttempt) -> Bool {
        guard attempt.status == .success else { return false }
        guard let validated = validatedTimestamps(for: attempt), !validated.isEmpty else { return false }
        return true
    }

    static func canExportSubtitles(for item: HistoryItem) -> Bool {
        guard let attempt = item.authoritativeAttempt() else { return false }
        return canExportSubtitles(for: attempt)
    }

    static func exportOptions(for attempt: TranscriptionAttempt) -> [ExportFormat] {
        var opts: [ExportFormat] = []
        if canExportTXT(for: attempt) {
            opts.append(.txt)
            opts.append(.markdown)
        }
        if canExportSubtitles(for: attempt) {
            opts.append(.srt)
            opts.append(.vtt)
        }
        return opts
    }

    static func exportOptions(for item: HistoryItem) -> [ExportFormat] {
        guard let attempt = item.authoritativeAttempt() else { return [] }
        return exportOptions(for: attempt)
    }

    static func validatedTimestamps(for attempt: TranscriptionAttempt) -> [WordTimestamp]? {
        guard let ts = attempt.wordTimestamps, !ts.isEmpty else { return nil }
        for t in ts {
            if t.word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            if !t.startSeconds.isFinite || !t.endSeconds.isFinite { return nil }
            if t.startSeconds < 0 || t.endSeconds < 0 { return nil }
            if t.endSeconds < t.startSeconds { return nil }
        }
        return ts
    }

    static func validatedTimestamps(for timestamps: [WordTimestamp]) -> [WordTimestamp]? {
        if timestamps.isEmpty { return nil }
        for t in timestamps {
            if t.word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            if !t.startSeconds.isFinite || !t.endSeconds.isFinite { return nil }
            if t.startSeconds < 0 || t.endSeconds < 0 { return nil }
            if t.endSeconds < t.startSeconds { return nil }
        }
        return timestamps
    }

    static func txtContent(for text: String) -> String {
        text
    }

    static func markdownContent(for text: String, title: String? = nil) -> String {
        if let title, !title.isEmpty {
            return "# \(title)\n\n\(text)\n"
        }
        return text
    }

    static func srtContent(for attempt: TranscriptionAttempt) -> String? {
        guard canExportSubtitles(for: attempt) else { return nil }
        guard let timestamps = validatedTimestamps(for: attempt) else { return nil }
        return srtContent(for: timestamps)
    }

    static func srtContent(for timestamps: [WordTimestamp]) -> String? {
        guard let validated = validatedTimestamps(for: timestamps) else { return nil }
        var lines: [String] = []
        for (idx, ts) in validated.enumerated() {
            let start = formatSRTTime(ts.startSeconds)
            let end = formatSRTTime(ts.endSeconds)
            lines.append("\(idx + 1)")
            lines.append("\(start) --> \(end)")
            lines.append(ts.word)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    static func vttContent(for attempt: TranscriptionAttempt) -> String? {
        guard canExportSubtitles(for: attempt) else { return nil }
        guard let timestamps = validatedTimestamps(for: attempt) else { return nil }
        return vttContent(for: timestamps)
    }

    static func vttContent(for timestamps: [WordTimestamp]) -> String? {
        guard let validated = validatedTimestamps(for: timestamps) else { return nil }
        var lines: [String] = ["WEBVTT", ""]
        for ts in validated {
            let start = formatVTTTime(ts.startSeconds)
            let end = formatVTTTime(ts.endSeconds)
            lines.append("\(start) --> \(end)")
            lines.append(ts.word)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func formatSRTTime(_ seconds: Double) -> String {
        let totalMs = Int((seconds * 1000).rounded())
        let ms = totalMs % 1000
        let totalSec = totalMs / 1000
        let s = totalSec % 60
        let totalMin = totalSec / 60
        let m = totalMin % 60
        let h = totalMin / 60
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    private static func formatVTTTime(_ seconds: Double) -> String {
        let totalMs = Int((seconds * 1000).rounded())
        let ms = totalMs % 1000
        let totalSec = totalMs / 1000
        let s = totalSec % 60
        let totalMin = totalSec / 60
        let m = totalMin % 60
        let h = totalMin / 60
        return String(format: "%02d:%02d:%02d.%03d", h, m, s, ms)
    }

    static func suggestedFileName(for item: HistoryItem, format: ExportFormat) -> String {
        let base: String
        if let asset = item.audioAsset, let original = asset.originalFileName, !original.isEmpty {
            base = (original as NSString).deletingPathExtension
        } else if let asset = item.audioAsset {
            base = (asset.internalFileName as NSString).deletingPathExtension
        } else {
            base = "transcript_\(Int(item.createdAt.timeIntervalSince1970))"
        }
        let sanitized = base.replacingOccurrences(of: "/", with: "_")
        switch format {
        case .txt: return sanitized + ".txt"
        case .markdown: return sanitized + ".md"
        case .srt: return sanitized + ".srt"
        case .vtt: return sanitized + ".vtt"
        }
    }

    static func contentType(for format: ExportFormat) -> UTType {
        switch format {
        case .txt: return UTType.plainText
        case .markdown: return UTType(filenameExtension: "md") ?? UTType.plainText
        case .srt: return UTType(filenameExtension: "srt") ?? UTType.plainText
        case .vtt: return UTType(filenameExtension: "vtt") ?? UTType.plainText
        }
    }

    static func contentType(forExtension ext: String) -> UTType {
        let lower = ext.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower == "txt" { return UTType.plainText }
        if let t = UTType(filenameExtension: lower) { return t }
        return UTType.plainText
    }

    @MainActor
    static func presentSavePanel(content: String, suggestedName: String, allowedExtensions: [String], onSuccess: @escaping (URL) -> Void, onFailure: @escaping (String) -> Void) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = suggestedName
        panel.title = L10n.t("Save Transcript", "حفظ التفريغ")
        if let first = allowedExtensions.first {
            panel.allowedContentTypes = [contentType(forExtension: first)]
        }
        let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.identifier?.rawValue == "settings" })
        let handler: (NSApplication.ModalResponse) -> Void = { result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                onSuccess(url)
            } catch {
                onFailure(error.localizedDescription)
            }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            panel.begin(completionHandler: handler)
        }
    }
}
