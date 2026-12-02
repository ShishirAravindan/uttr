import Foundation
import NaturalLanguage

/// Splits text the way uttr's read-aloud does, plus variants to experiment with.
///
/// A spec is {"whole": true} for no splitting, or {"cap": 300, "leading": [60, 120]}:
/// uttr's rule with `cap` as the longest chunk, then the first chunks shortened
/// to the `leading` limits, cut at a clause where one fits.
enum Chunking {
    static func split(_ text: String, spec: [String: Any]) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if (spec["whole"] as? Bool) == true { return trimmed.isEmpty ? [] : [trimmed] }
        var chunks = uttr(text, maxCharacters: (spec["cap"] as? NSNumber)?.intValue ?? 300)
        let leading = (spec["leading"] as? [NSNumber])?.map(\.intValue) ?? []
        for (index, limit) in leading.enumerated() where index < chunks.count {
            if chunks[index].count > limit, let (head, tail) = cut(chunks[index], within: limit) {
                chunks[index] = head
                chunks.insert(tail, at: index + 1)
            }
        }
        return chunks
    }

    /// uttr's rule, copied from Swift/Speech/SpeechChunks.swift (SpeechChunks.split):
    /// sentences, with long ones split at word boundaries.
    static func uttr(_ text: String, maxCharacters: Int = 300) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            return true
        }

        var chunks: [String] = []
        for sentence in sentences {
            var current = ""
            for word in sentence.split(whereSeparator: \.isWhitespace) {
                if !current.isEmpty, current.count + word.count + 1 > maxCharacters {
                    chunks.append(current)
                    current = ""
                }
                current += current.isEmpty ? String(word) : " " + String(word)
            }
            if !current.isEmpty { chunks.append(current) }
        }
        return chunks
    }

    /// Cuts at the last clause break (, ; : – —) within `limit` that leaves a
    /// head of at least `minimum` characters, else at the last word break.
    static func cut(_ chunk: String, within limit: Int, minimum: Int = 12) -> (String, String)? {
        let characters = Array(chunk)
        let end = min(limit, characters.count - 1)
        guard end > 0 else { return nil }
        var clause: Int?
        var word: Int?
        for i in stride(from: end, through: 1, by: -1) {
            let c = characters[i - 1]
            if clause == nil, ",;:–—".contains(c), i >= minimum, i < characters.count, characters[i] == " " { clause = i }
            if word == nil, characters[i].isWhitespace, i >= 1 { word = i }
            if clause != nil { break }
        }
        guard let at = clause ?? word else { return nil }
        let head = String(characters[..<at]).trimmingCharacters(in: .whitespaces)
        let tail = String(characters[at...]).trimmingCharacters(in: .whitespaces)
        return head.isEmpty || tail.isEmpty ? nil : (head, tail)
    }
}
