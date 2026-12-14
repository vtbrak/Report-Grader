import Foundation
import PDFKit

/// Finds text in a report the way a reader means it: case, accents,
/// ligatures and curly quotes don't matter, any run of spaces or line breaks
/// matches any other, and a word split by a hyphen at the end of a line is
/// found whole. A match never runs from one page onto the next.
public enum ReportSearch {
    public struct Match: Equatable, Sendable {
        public var page: Int
        /// Characters on the page, for `PDFPage.selection(for:)`.
        public var range: NSRange
    }

    /// Every match of the query in the document, in reading order.
    public static func matches(of query: String, in document: PDFDocument) -> [Match] {
        let wanted = Folded(query).characters
        guard wanted.contains(where: { $0 != " " }) else { return [] }
        var found: [Match] = []
        for index in 0..<document.pageCount {
            guard let text = document.page(at: index)?.string, !text.isEmpty else { continue }
            found += matches(of: wanted, in: text).map { Match(page: index, range: $0) }
        }
        return found
    }

    /// The matches on one page's text.
    public static func matches(of query: String, inPageText text: String) -> [NSRange] {
        matches(of: Folded(query).characters, in: text)
    }

    private static func matches(of wanted: [Character], in text: String) -> [NSRange] {
        let page = Folded(text, joinsLineEndHyphens: true)
        let have = page.characters
        guard wanted.count <= have.count else { return [] }
        var ranges: [NSRange] = []
        var start = 0
        while start + wanted.count <= have.count {
            if have[start] == wanted[0], Array(have[start..<start + wanted.count]) == wanted {
                let first = page.sources[start], last = page.sources[start + wanted.count - 1]
                ranges.append(NSRange(location: first.location, length: NSMaxRange(last) - first.location))
                start += wanted.count
            } else {
                start += 1
            }
        }
        return ranges
    }

    /// Text reduced to what matters for finding, with where each character
    /// came from.
    struct Folded {
        var characters: [Character] = []
        var sources: [NSRange] = []

        init(_ text: String, joinsLineEndHyphens: Bool = false) {
            let string = text as NSString
            var pieces: [(String, NSRange)] = []
            string.enumerateSubstrings(in: NSRange(location: 0, length: string.length),
                                       options: .byComposedCharacterSequences) { piece, range, _, _ in
                if let piece { pieces.append((piece, range)) }
            }
            var index = 0
            while index < pieces.count {
                let (piece, range) = pieces[index]
                if piece.allSatisfy(\.isWhitespace) || piece.unicodeScalars.allSatisfy(Self.isInvisible) {
                    if piece.allSatisfy(\.isWhitespace), let last = characters.last, last != " " {
                        characters.append(" ")
                        sources.append(range)
                    }
                    index += 1
                    continue
                }
                // "photo-" at a line end and "synthesis" on the next line.
                if joinsLineEndHyphens, Self.isHyphen(piece), let after = Self.lineBreakEnd(after: index, in: pieces),
                   after < pieces.count, pieces[after].0.first?.isLowercase == true,
                   characters.last.map({ $0 != " " }) == true {
                    index = after
                    continue
                }
                for character in Self.fold(piece) {
                    characters.append(character)
                    sources.append(range)
                }
                index += 1
            }
            while characters.last == " " {
                characters.removeLast()
                sources.removeLast()
            }
        }

        /// Where the next word starts, if only spaces and at least one line
        /// break come after the piece at `index`.
        private static func lineBreakEnd(after index: Int, in pieces: [(String, NSRange)]) -> Int? {
            var next = index + 1
            var sawBreak = false
            while next < pieces.count, pieces[next].0.allSatisfy(\.isWhitespace) {
                if pieces[next].0.contains(where: \.isNewline) { sawBreak = true }
                next += 1
            }
            return sawBreak ? next : nil
        }

        private static func isHyphen(_ piece: String) -> Bool {
            ["-", "\u{2010}", "\u{2011}", "\u{00AD}"].contains(piece)
        }

        private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
            ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}"].contains(scalar)
        }

        private static func fold(_ piece: String) -> String {
            let quotes: [String: String] = ["\u{2018}": "'", "\u{2019}": "'", "\u{201C}": "\"", "\u{201D}": "\""]
            if let quote = quotes[piece] { return quote }
            return piece.precomposedStringWithCompatibilityMapping
                .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        }
    }
}
