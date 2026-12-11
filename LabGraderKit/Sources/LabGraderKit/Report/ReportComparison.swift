import Foundation
import PDFKit

/// The words of a report, in reading order, as they're compared between a
/// draft and its resubmission.
///
/// Each word keeps where it is (its page and its characters in the page's
/// text) and a comparison key that ignores what doesn't matter: spacing,
/// a word split by a hyphen at the end of a line, curly or straight
/// quotes, and ligatures.
public struct ReportWords: Sendable {
    public struct Word: Sendable, Equatable {
        /// What's compared.
        public var key: String
        public var page: Int
        /// The word's characters in the page's text (`PDFPage.string`).
        public var range: NSRange
    }

    public var words: [Word]

    public var hasText: Bool { !words.isEmpty }

    public init(words: [Word]) {
        self.words = words
    }

    public init(document: PDFDocument) {
        var words: [Word] = []
        for index in 0..<document.pageCount {
            guard let text = document.page(at: index)?.string as NSString? else { continue }
            words += Self.words(in: text, page: index)
        }
        self.words = words
    }

    /// The words in one page's text.
    static func words(in text: NSString, page: Int) -> [Word] {
        var found: [(range: NSRange, brokenLine: Bool)] = []
        let length = text.length
        var position = 0
        var sawLineBreak = false
        while position < length {
            let character = text.character(at: position)
            if isSpace(character) {
                if character == 10 || character == 13 { sawLineBreak = true }
                position += 1
                continue
            }
            let start = position
            while position < length, !isSpace(text.character(at: position)) { position += 1 }
            found.append((NSRange(location: start, length: position - start), sawLineBreak))
            sawLineBreak = false
        }

        var words: [Word] = []
        var index = 0
        while index < found.count {
            var range = found[index].range
            var key = normalized(text.substring(with: range))
            // "photo-" at the end of a line and "synthesis" on the next.
            if index + 1 < found.count, found[index + 1].brokenLine, key.count > 1,
               key.hasSuffix("-") || key.hasSuffix("\u{00AD}") {
                let next = found[index + 1].range
                let nextKey = normalized(text.substring(with: next))
                if let first = nextKey.unicodeScalars.first, CharacterSet.lowercaseLetters.contains(first) {
                    key = String(key.dropLast()) + nextKey
                    range = NSUnionRange(range, next)
                    index += 1
                }
            }
            if !key.isEmpty { words.append(Word(key: key, page: page, range: range)) }
            index += 1
        }
        return words
    }

    private static func isSpace(_ character: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(character) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    /// The comparison key for a word.
    static func normalized(_ word: String) -> String {
        var result = ""
        for scalar in word.precomposedStringWithCompatibilityMapping.unicodeScalars {
            switch scalar {
            case "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}", "\u{2032}", "`": result.append("'")
            case "\u{201C}", "\u{201D}", "\u{201E}", "\u{201F}", "\u{2033}": result.append("\"")
            case "\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}": break
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

/// Which words two reports share, found the way a careful reader would
/// line them up: words that appear once in each report anchor the match,
/// and the stretches between anchors are matched word by word.
public struct WordMatch: Sendable {
    /// For each word of the first report, the matching word of the second,
    /// or nil if it was deleted.
    public var newIndex: [Int?]
    /// For each word of the second report, whether it matches a word of the
    /// first (false: it was added).
    public var isMatched: [Bool]

    /// The largest stretch compared word by word, in words × words. Bigger
    /// stretches with no anchors in them count as rewritten.
    static let longestStretch = 2_000_000

    public init(old: [String], new: [String]) {
        var ids: [String: Int] = [:]
        func id(_ word: String) -> Int {
            if let known = ids[word] { return known }
            ids[word] = ids.count
            return ids.count - 1
        }
        let a = old.map(id)
        let b = new.map(id)
        var pairs: [(Int, Int)] = []
        Self.match(a, 0, a.count, b, 0, b.count, into: &pairs)
        var newIndex = [Int?](repeating: nil, count: a.count)
        var isMatched = [Bool](repeating: false, count: b.count)
        for (i, j) in pairs {
            newIndex[i] = j
            isMatched[j] = true
        }
        self.newIndex = newIndex
        self.isMatched = isMatched
    }

    private static func match(_ a: [Int], _ aStart: Int, _ aEnd: Int,
                              _ b: [Int], _ bStart: Int, _ bEnd: Int, into pairs: inout [(Int, Int)]) {
        var aLo = aStart, aHi = aEnd, bLo = bStart, bHi = bEnd
        // The same words at the start and end.
        while aLo < aHi, bLo < bHi, a[aLo] == b[bLo] {
            pairs.append((aLo, bLo))
            aLo += 1
            bLo += 1
        }
        var tail: [(Int, Int)] = []
        while aLo < aHi, bLo < bHi, a[aHi - 1] == b[bHi - 1] {
            aHi -= 1
            bHi -= 1
            tail.append((aHi, bHi))
        }
        defer { pairs += tail.reversed() }
        guard aLo < aHi, bLo < bHi else { return }

        // Words that appear exactly once on each side.
        var counts: [Int: (a: Int, aAt: Int, b: Int, bAt: Int)] = [:]
        for i in aLo..<aHi {
            var entry = counts[a[i]] ?? (0, 0, 0, 0)
            entry.a += 1
            entry.aAt = i
            counts[a[i]] = entry
        }
        for j in bLo..<bHi {
            guard var entry = counts[b[j]] else { continue }
            entry.b += 1
            entry.bAt = j
            counts[b[j]] = entry
        }
        let unique = counts.values.filter { $0.a == 1 && $0.b == 1 }
            .map { ($0.aAt, $0.bAt) }
            .sorted { $0.0 < $1.0 }
        let anchors = longestIncreasing(unique)

        if anchors.isEmpty {
            matchWordByWord(a, aLo, aHi, b, bLo, bHi, into: &pairs)
            return
        }
        var i = aLo, j = bLo
        for (ai, bj) in anchors {
            match(a, i, ai, b, j, bj, into: &pairs)
            pairs.append((ai, bj))
            i = ai + 1
            j = bj + 1
        }
        match(a, i, aHi, b, j, bHi, into: &pairs)
    }

    /// The longest run of pairs whose second halves also increase.
    private static func longestIncreasing(_ pairs: [(Int, Int)]) -> [(Int, Int)] {
        guard !pairs.isEmpty else { return [] }
        var tails: [Int] = []          // index into pairs of the smallest tail for each length
        var previous = [Int](repeating: -1, count: pairs.count)
        for (index, pair) in pairs.enumerated() {
            var lo = 0, hi = tails.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if pairs[tails[mid]].1 < pair.1 { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0 { previous[index] = tails[lo - 1] }
            if lo == tails.count { tails.append(index) } else { tails[lo] = index }
        }
        var result: [(Int, Int)] = []
        var index = tails.last!
        while index >= 0 {
            result.append(pairs[index])
            index = previous[index]
        }
        return result.reversed()
    }

    /// The longest common run of words, for a stretch with no anchors.
    private static func matchWordByWord(_ a: [Int], _ aLo: Int, _ aHi: Int,
                                        _ b: [Int], _ bLo: Int, _ bHi: Int, into pairs: inout [(Int, Int)]) {
        let n = aHi - aLo, m = bHi - bLo
        guard n > 0, m > 0, n * m <= longestStretch else { return }
        // lengths[i][j]: common words in a[aLo + i...] and b[bLo + j...].
        let width = m + 1
        var lengths = [UInt16](repeating: 0, count: (n + 1) * width)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lengths[i * width + j] = a[aLo + i] == b[bLo + j]
                    ? lengths[(i + 1) * width + j + 1] &+ 1
                    : max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
            }
        }
        var i = 0, j = 0
        while i < n, j < m {
            if a[aLo + i] == b[bLo + j] {
                pairs.append((aLo + i, bLo + j))
                i += 1
                j += 1
            } else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
    }
}

/// What changed between a student's draft and their resubmission, where to
/// mark it on the resubmission, and what happened to the text of each
/// comment placed on the draft.
public struct ResubmissionComparison: Sendable {
    /// What happened to the words a draft comment was on.
    public enum Fate: String, Sendable, Codable {
        /// The same words are in the resubmission (perhaps moved).
        case unchanged
        /// Some of the words were changed, or replaced with new wording.
        case revised
        /// The passage is gone.
        case removed
    }

    /// Where words were deleted: a thin marker between the words around them.
    public struct Deletion: Sendable {
        public var page: Int
        public var marker: PageRect
        /// The deleted words.
        public var text: String
    }

    /// The marks for one page of the resubmission.
    public struct PageMarks: Sendable {
        /// Added words, one rectangle per line.
        public var added: [PageRect] = []
        public var deletions: [Deletion] = []
        /// The lines with a change, as bottom and top in page coordinates,
        /// for the bars in the left margin.
        public var changedLines: [ClosedRange<Double>] = []
    }

    /// One change to step to with the next and previous change buttons.
    public struct Stop: Sendable {
        public var page: Int
        public var rect: PageRect
    }

    /// A comment placed on the draft, as it falls on the resubmission.
    public struct DraftComment: Sendable {
        public var id: UUID
        public var fate: Fate
        public var page: Int
        /// The words it goes on in the resubmission, or nil for a pin.
        public var range: NSRange?
        /// Those words' highlight, one rectangle per line.
        public var highlight: [PageRect]
        public var quoted: String
        /// Where a pin goes: on the deletion marker for removed text, or
        /// next to the same words for a comment pinned on the draft.
        public var pin: CGPoint?

        /// Where to draw the comment's dashed outline.
        public var outline: [PageRect] {
            if !highlight.isEmpty { return highlight }
            guard let pin else { return [] }
            return [PageRect(x: pin.x - 7, y: pin.y - 7, width: 14, height: 14)]
        }
    }

    /// What's needed of a comment placed on the draft.
    public struct DraftCommentInput: Sendable, Hashable {
        public var id: UUID
        public var page: Int
        public var range: NSRange?
        public var pin: CGPoint

        public init(id: UUID, page: Int, range: NSRange?, pin: CGPoint) {
            self.id = id
            self.page = page
            self.range = range
            self.pin = pin
        }

        public static func == (a: Self, b: Self) -> Bool {
            a.id == b.id && a.page == b.page && a.range == b.range && a.pin.x == b.pin.x && a.pin.y == b.pin.y
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(id)
            hasher.combine(page)
            hasher.combine(range?.location)
            hasher.combine(range?.length)
        }
    }

    /// Why two reports can't be compared.
    public enum Problem: Error, Sendable {
        case draftHasNoText
        case resubmissionHasNoText
        case unreadable

        public var message: String {
            switch self {
            case .draftHasNoText: "The draft has no text to compare (it may be scanned)."
            case .resubmissionHasNoText: "The resubmission has no text to compare (it may be scanned)."
            case .unreadable: "One of the reports couldn’t be opened."
            }
        }
    }

    public var pages: [Int: PageMarks]
    public var stops: [Stop]
    public var draftComments: [UUID: DraftComment]
    public var addedWords: Int
    public var deletedWords: Int

    public var hasChanges: Bool { !stops.isEmpty }

    // MARK: Comparing

    /// Compares two reports' PDFs. Safe to call off the main thread.
    public static func compare(draft: Data, resubmission: Data,
                               comments: [DraftCommentInput]) -> Result<Self, Problem> {
        guard let old = PDFDocument(data: draft), let new = PDFDocument(data: resubmission) else {
            return .failure(.unreadable)
        }
        return compare(draft: old, resubmission: new, comments: comments)
    }

    /// Compares two reports. The resubmission's pages must not be widened.
    public static func compare(draft: PDFDocument, resubmission: PDFDocument,
                               comments: [DraftCommentInput]) -> Result<Self, Problem> {
        let old = ReportWords(document: draft)
        let new = ReportWords(document: resubmission)
        guard old.hasText else { return .failure(.draftHasNoText) }
        guard new.hasText else { return .failure(.resubmissionHasNoText) }
        let match = WordMatch(old: old.words.map(\.key), new: new.words.map(\.key))
        var builder = Builder(old: old, new: new, match: match, draft: draft, resubmission: resubmission)
        return .success(builder.build(comments: comments))
    }

    /// Works out the marks and comment places from the matched words.
    private struct Builder {
        let old: ReportWords
        let new: ReportWords
        let match: WordMatch
        let draft: PDFDocument
        let resubmission: PDFDocument
        var boundsCache: [Int: CGRect] = [:]

        init(old: ReportWords, new: ReportWords, match: WordMatch, draft: PDFDocument, resubmission: PDFDocument) {
            self.old = old
            self.new = new
            self.match = match
            self.draft = draft
            self.resubmission = resubmission
        }

        mutating func build(comments: [DraftCommentInput]) -> ResubmissionComparison {
            var pages: [Int: PageMarks] = [:]
            var stops: [(order: Int, stop: Stop)] = []

            // Added words, in runs.
            var index = 0
            var added = 0
            while index < new.words.count {
                guard !match.isMatched[index] else { index += 1; continue }
                let start = index
                while index < new.words.count, !match.isMatched[index], new.words[index].page == new.words[start].page {
                    index += 1
                }
                added += index - start
                let page = new.words[start].page
                let range = NSUnionRange(new.words[start].range, new.words[index - 1].range)
                let rects = lineRects(range, page: page)
                guard !rects.isEmpty else { continue }
                pages[page, default: PageMarks()].added += rects
                stops.append((start, Stop(page: page, rect: rects[0])))
            }

            // Deleted words, in runs, each marked before the next word kept.
            var deleted = 0
            index = 0
            while index < old.words.count {
                guard match.newIndex[index] == nil else { index += 1; continue }
                let start = index
                while index < old.words.count, match.newIndex[index] == nil { index += 1 }
                deleted += index - start
                let text = old.words[start..<index].map(\.key).joined(separator: " ")
                guard let (page, marker) = deletionMarker(beforeNew: nextNewIndex(afterOld: index - 1)) else { continue }
                pages[page, default: PageMarks()].deletions.append(Deletion(page: page, marker: marker, text: text))
                stops.append((nextNewIndex(afterOld: index - 1), Stop(page: page, rect: marker)))
            }

            for page in pages.keys {
                let marks = pages[page]!
                let spans = marks.added.map { ($0.y, $0.y + $0.height) }
                    + marks.deletions.map { ($0.marker.y, $0.marker.y + $0.marker.height) }
                pages[page]!.changedLines = Self.merged(spans)
            }

            // Changes in reading order: by word, then down the page.
            let ordered = stops.sorted { a, b in
                if a.order != b.order { return a.order < b.order }
                return a.stop.rect.y > b.stop.rect.y
            }.map(\.stop)
            var merged: [Stop] = []
            for stop in ordered {
                // A replacement (deleted and added words in one place) is one stop.
                if let last = merged.last, last.page == stop.page, abs(last.rect.y - stop.rect.y) < 2,
                   abs(last.rect.x - stop.rect.x) < 4 { continue }
                merged.append(stop)
            }

            var placed: [UUID: DraftComment] = [:]
            for comment in comments {
                if let result = place(comment) { placed[comment.id] = result }
            }
            return ResubmissionComparison(pages: pages, stops: merged, draftComments: placed,
                                          addedWords: added, deletedWords: deleted)
        }

        static func merged(_ spans: [(Double, Double)]) -> [ClosedRange<Double>] {
            var result: [ClosedRange<Double>] = []
            for (low, high) in spans.sorted(by: { $0.0 < $1.0 }) {
                if let last = result.last, low <= last.upperBound + 1 {
                    result[result.count - 1] = last.lowerBound...max(last.upperBound, high)
                } else {
                    result.append(low...max(low, high))
                }
            }
            return result
        }

        // MARK: Geometry

        func lineRects(_ range: NSRange, page: Int) -> [PageRect] {
            guard let pdfPage = resubmission.page(at: page), let selection = pdfPage.selection(for: range) else { return [] }
            return selection.selectionsByLine()
                .map { $0.bounds(for: pdfPage) }
                .filter { $0.width > 0.5 && $0.height > 0.5 }
                .map { PageRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
        }

        /// A word of the resubmission's bounds on its page.
        mutating func newBounds(_ index: Int) -> CGRect? {
            if let known = boundsCache[index] { return known }
            let word = new.words[index]
            guard let page = resubmission.page(at: word.page),
                  let selection = page.selection(for: NSRange(location: word.range.location, length: 1)) else { return nil }
            var bounds = selection.bounds(for: page)
            if let whole = page.selection(for: word.range)?.selectionsByLine().first?.bounds(for: page),
               !whole.isEmpty {
                bounds = bounds.union(CGRect(x: whole.minX, y: bounds.minY, width: whole.width, height: bounds.height))
            }
            guard !bounds.isEmpty else { return nil }
            boundsCache[index] = bounds
            return bounds
        }

        /// The first word of the resubmission matched to a draft word after
        /// `index`, or the end.
        func nextNewIndex(afterOld index: Int) -> Int {
            var i = index + 1
            while i < old.words.count {
                if let j = match.newIndex[i] { return j }
                i += 1
            }
            return new.words.count
        }

        /// The last word of the resubmission matched to a draft word before
        /// `index`, or -1.
        func previousNewIndex(beforeOld index: Int) -> Int {
            var i = index - 1
            while i >= 0 {
                if let j = match.newIndex[i] { return j }
                i -= 1
            }
            return -1
        }

        /// A deletion marker just before a resubmission word (or after the
        /// last word, at the end).
        mutating func deletionMarker(beforeNew index: Int) -> (page: Int, rect: PageRect)? {
            if index < new.words.count, let bounds = newBounds(index) {
                return (new.words[index].page,
                        PageRect(x: bounds.minX - 2.5, y: bounds.minY, width: 2, height: bounds.height))
            }
            let last = new.words.count - 1
            guard last >= 0, let bounds = newBounds(last) else { return nil }
            return (new.words[last].page, PageRect(x: bounds.maxX + 0.5, y: bounds.minY, width: 2, height: bounds.height))
        }

        // MARK: Draft comments

        mutating func place(_ comment: DraftCommentInput) -> DraftComment? {
            let onPage = old.words.indices.filter { old.words[$0].page == comment.page }
            if let range = comment.range {
                let covered = onPage.filter { NSIntersectionRange(old.words[$0].range, range).length > 0 }
                if let first = covered.first, let last = covered.last {
                    return placeText(comment.id, first..<(last + 1))
                }
            }
            return placePin(comment, wordsOnPage: onPage)
        }

        /// A comment on words: on the same words if they're still there,
        /// on the wording that replaced them, or as a pin where they were.
        mutating func placeText(_ id: UUID, _ words: Range<Int>) -> DraftComment? {
            let keys = words.map { old.words[$0].key }
            let expected = match.newIndex[words].compactMap { $0 }.first
                ?? max(0, previousNewIndex(beforeOld: words.lowerBound) + 1)
            if let found = occurrence(of: keys, near: expected) {
                return textComment(id, .unchanged, found)
            }

            let kept = match.newIndex[words].compactMap { $0 }
            if let low = kept.min(), let high = kept.max() {
                return textComment(id, .revised, low..<(high + 1))
            }
            // Nothing kept: new wording in the same place, or nothing at all.
            // The deleted words around the comment and the words added in
            // their place are paired sentence by sentence, in order; the
            // comment goes on the new sentences paired with its own, and is
            // removed if its sentences have none.
            var deletedStart = words.lowerBound
            while deletedStart > 0, match.newIndex[deletedStart - 1] == nil { deletedStart -= 1 }
            var deletedEnd = words.upperBound
            while deletedEnd < old.words.count, match.newIndex[deletedEnd] == nil { deletedEnd += 1 }
            let start = previousNewIndex(beforeOld: words.lowerBound) + 1
            let end = nextNewIndex(afterOld: words.upperBound - 1)
            let oldSentences = Self.sentences(deletedStart..<deletedEnd, in: old)
            let newSentences = Self.sentences(start..<end, in: new)
            let paired = oldSentences.indices
                .filter { oldSentences[$0].overlaps(words) && $0 < newSentences.count }
                .map { newSentences[$0] }
            if let first = paired.first, let last = paired.last {
                return textComment(id, .revised, first.lowerBound..<last.upperBound)
            }
            guard let (page, marker) = deletionMarker(beforeNew: end) else { return nil }
            let pin = CGPoint(x: marker.x + marker.width / 2, y: marker.y + marker.height / 2)
            return DraftComment(id: id, fate: .removed, page: page, range: nil, highlight: [], quoted: "", pin: pin)
        }

        /// A run of words split into sentences, after each word that ends one.
        static func sentences(_ run: Range<Int>, in report: ReportWords) -> [Range<Int>] {
            var result: [Range<Int>] = []
            var start = run.lowerBound
            for index in run {
                let key = report.words[index].key.trimmingCharacters(in: CharacterSet(charactersIn: "\"')]"))
                if key.hasSuffix(".") || key.hasSuffix("?") || key.hasSuffix("!") {
                    result.append(start..<(index + 1))
                    start = index + 1
                }
            }
            if start < run.upperBound { result.append(start..<run.upperBound) }
            return result
        }

        /// Where the same words appear in the resubmission, closest to where
        /// they'd be expected.
        func occurrence(of keys: [String], near expected: Int) -> Range<Int>? {
            guard let first = keys.first, keys.count <= new.words.count else { return nil }
            var best: Range<Int>?
            var bestDistance = Int.max
            for start in 0...(new.words.count - keys.count) where new.words[start].key == first {
                var same = true
                for offset in 1..<max(keys.count, 1) where new.words[start + offset].key != keys[offset] {
                    same = false
                    break
                }
                guard same else { continue }
                let distance = abs(start - expected)
                if distance < bestDistance {
                    best = start..<(start + keys.count)
                    bestDistance = distance
                }
            }
            return best
        }

        /// A comment on resubmission words, kept to the first page they're on.
        func textComment(_ id: UUID, _ fate: Fate, _ words: Range<Int>) -> DraftComment? {
            guard !words.isEmpty else { return nil }
            let page = new.words[words.lowerBound].page
            let onPage = words.filter { new.words[$0].page == page }
            guard let last = onPage.last, let pdfPage = resubmission.page(at: page) else { return nil }
            let range = NSUnionRange(new.words[words.lowerBound].range, new.words[last].range)
            guard let highlight = ReportText.highlight(on: pdfPage, range: range) else { return nil }
            return DraftComment(id: id, fate: fate, page: page, range: range,
                                highlight: highlight.rects, quoted: highlight.quoted, pin: nil)
        }

        /// A comment pinned on the draft: next to the same word in the
        /// resubmission as on the draft, or at the same spot on a page with
        /// no words (a figure).
        mutating func placePin(_ comment: DraftCommentInput, wordsOnPage: [Int]) -> DraftComment? {
            guard let draftPage = draft.page(at: comment.page) else { return nil }
            var nearest: (index: Int, bounds: CGRect, distance: CGFloat)?
            for index in wordsOnPage {
                let word = old.words[index]
                guard let bounds = draftPage.selection(for: word.range)?.bounds(for: draftPage), !bounds.isEmpty else {
                    continue
                }
                let dx = max(bounds.minX - comment.pin.x, 0, comment.pin.x - bounds.maxX)
                let dy = max(bounds.minY - comment.pin.y, 0, comment.pin.y - bounds.maxY)
                let distance = hypot(dx, dy)
                if distance < (nearest?.distance ?? .infinity) { nearest = (index, bounds, distance) }
            }
            guard let nearest else {
                let page = min(comment.page, resubmission.pageCount - 1)
                guard page >= 0, let pdfPage = resubmission.page(at: page) else { return nil }
                let box = pdfPage.bounds(for: .mediaBox)
                let pin = CGPoint(x: min(max(comment.pin.x, box.minX + 8), box.maxX - 8),
                                  y: min(max(comment.pin.y, box.minY + 8), box.maxY - 8))
                return DraftComment(id: comment.id, fate: .unchanged, page: page, range: nil,
                                    highlight: [], quoted: "", pin: pin)
            }
            let offset = CGPoint(x: comment.pin.x - nearest.bounds.minX, y: comment.pin.y - nearest.bounds.minY)
            let fate: Fate
            let target: Int
            if let same = match.newIndex[nearest.index] {
                fate = .unchanged
                target = same
            } else {
                fate = .revised
                target = min(nextNewIndex(afterOld: nearest.index), new.words.count - 1)
            }
            guard let bounds = newBounds(target), let pdfPage = resubmission.page(at: new.words[target].page) else {
                return nil
            }
            let box = pdfPage.bounds(for: .mediaBox)
            let pin = CGPoint(x: min(max(bounds.minX + offset.x, box.minX + 8), box.maxX - 8),
                              y: min(max(bounds.minY + offset.y, box.minY + 8), box.maxY - 8))
            return DraftComment(id: comment.id, fate: fate, page: new.words[target].page, range: nil,
                                highlight: [], quoted: "", pin: pin)
        }
    }
}
