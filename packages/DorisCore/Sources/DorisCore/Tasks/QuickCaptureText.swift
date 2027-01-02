import Foundation

/// Turns what was typed or dictated into the quick-capture page into a
/// to-do: a title short enough for a list row, and the rest as its content.
public enum QuickCaptureText {
    /// Longest first line that still reads as a title.
    static let titleLimit = 40

    /// - A short first line is the title; any lines under it are the content.
    /// - A long first line (dictation comes as one paragraph) gives its first
    ///   sentence as the title, cut with "…" if that is long too. The content
    ///   then keeps the whole text, so nothing said is lost.
    public static func split(_ raw: String) -> (title: String, body: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ("", "") }

        let end = text.firstIndex(where: \.isNewline) ?? text.endIndex
        let first = text[..<end].trimmingCharacters(in: .whitespaces)
        if first.count <= titleLimit {
            return (first, text[end...].trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let sentence = firstSentence(of: first)
        if sentence.count <= titleLimit { return (sentence, text) }
        return (sentence.prefix(titleLimit).trimmingCharacters(in: .whitespaces) + "…", text)
    }

    /// Up to the first sentence mark. A plain "." only counts before a
    /// space, so "3.5" and "doris.app" stay whole.
    private static func firstSentence(of line: String) -> String {
        var i = line.startIndex
        while i < line.endIndex {
            let next = line.index(after: i)
            let c = line[i]
            let ends = "。！？；!?;".contains(c)
                || (c == "." && next < line.endIndex && line[next].isWhitespace)
            if ends, i > line.startIndex {
                // "？" and "！" belong to the title; a full stop doesn't.
                let keep = "！？!?".contains(c) ? next : i
                return line[..<keep].trimmingCharacters(in: .whitespaces)
            }
            i = next
        }
        return line
    }
}
