import Foundation

/// Word-level difference between two transcripts, for highlighting in the
/// A/B chooser. Words are compared after trimming punctuation, so "العرض،"
/// and "العرض" count as the same word.
enum WordDiff {
    struct Word: Equatable {
        let text: String
        let changed: Bool
    }

    /// Returns both transcripts split into words, each marked `changed` when
    /// it is not part of the longest common subsequence of the two.
    static func compare(_ a: String, _ b: String) -> (a: [Word], b: [Word]) {
        let wordsA = split(a)
        let wordsB = split(b)
        let keysA = wordsA.map(normalize)
        let keysB = wordsB.map(normalize)
        let (inA, inB) = commonIndices(keysA, keysB)
        return (
            wordsA.enumerated().map { Word(text: $1, changed: !inA.contains($0)) },
            wordsB.enumerated().map { Word(text: $1, changed: !inB.contains($0)) }
        )
    }

    private static func split(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func normalize(_ word: String) -> String {
        word.trimmingCharacters(in: .punctuationCharacters.union(.symbols)).lowercased()
    }

    /// Indices of the words in each list that belong to their LCS.
    private static func commonIndices(_ a: [String], _ b: [String]) -> (Set<Int>, Set<Int>) {
        guard !a.isEmpty, !b.isEmpty else { return ([], []) }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var i = 0
        var j = 0
        var inA = Set<Int>()
        var inB = Set<Int>()
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                inA.insert(i)
                inB.insert(j)
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return (inA, inB)
    }
}
