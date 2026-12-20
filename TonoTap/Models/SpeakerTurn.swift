import Foundation

/// One stretch of speech by one speaker (Gemini diarization). `speaker` is the
/// provider's raw label ("spk_1", "spk:0"...), kept as an opaque id.
struct SpeakerTurn: Codable, Sendable, Equatable {
    let speaker: String
    let text: String
}

enum SpeakerTurns {
    /// Joins consecutive pieces from the same speaker into one turn. Works for
    /// word-level pieces (timestamps on) and segment-level pieces (off).
    static func merge(_ pieces: [(speaker: String, text: String)]) -> [SpeakerTurn] {
        var turns: [SpeakerTurn] = []
        for piece in pieces {
            let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let last = turns.last, last.speaker == piece.speaker {
                turns[turns.count - 1] = SpeakerTurn(speaker: last.speaker, text: last.text + " " + text)
            } else {
                turns.append(SpeakerTurn(speaker: piece.speaker, text: text))
            }
        }
        return turns
    }

    /// Speaker labels in order of first appearance: index 0 is "Speaker 1".
    static func orderedSpeakers(in turns: [SpeakerTurn]) -> [String] {
        var seen: [String] = []
        for turn in turns where !seen.contains(turn.speaker) { seen.append(turn.speaker) }
        return seen
    }

    /// Plain text with a name before each turn, for copy and export.
    static func labeledText(_ turns: [SpeakerTurn], name: (String) -> String) -> String {
        turns.map { "\(name($0.speaker)): \($0.text)" }.joined(separator: "\n\n")
    }
}
