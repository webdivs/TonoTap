import Foundation

/// A user-defined text substitution applied to every transcription before
/// pasting: fixes provider misrecognitions of names and technical terms
/// (e.g. "ريأكت" → "React", "جيت هب" → "GitHub").
struct ReplacementRule: Identifiable, Codable, Sendable, Equatable {
    var id: UUID
    /// Literal text to search for (no regex: predictable for non-technical edits).
    var from: String
    var to: String
    var isEnabled: Bool

    init(id: UUID = UUID(), from: String = "", to: String = "", isEnabled: Bool = true) {
        self.id = id
        self.from = from
        self.to = to
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, from, to
        case isEnabled = "is_enabled"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        from = try container.decodeIfPresent(String.self, forKey: .from) ?? ""
        to = try container.decodeIfPresent(String.self, forKey: .to) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}

enum TextReplacer {
    /// Applies enabled rules in order. Literal, case-sensitive substring
    /// replacement: Arabic has no letter case, and exactness keeps the
    /// behavior predictable for the user editing the table.
    static func apply(_ rules: [ReplacementRule], to text: String) -> String {
        var result = text
        for rule in rules where rule.isEnabled && !rule.from.isEmpty {
            result = result.replacingOccurrences(of: rule.from, with: rule.to)
        }
        return result
    }
}
