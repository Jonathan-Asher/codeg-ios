import Foundation

// A long press on a reply copies the part under the finger: a paragraph, a
// heading, a quote, a table, a code block or one list item, or the list or
// the section it is in. The parser (`MarkdownContent.parse`) records where
// each part is in the source, so what is copied is cut from the source rather
// than rebuilt from the parsed blocks.

/// Something a long press can lift: a block, or one item of a list.
struct MarkdownPart {
    enum Kind: Equatable {
        case paragraph
        case heading(Int)
        /// A list item, with its number in a numbered list.
        case item(number: Int?)
        case quote
        case code
        case rule
        case table
    }

    let kind: Kind
    /// The block it is, or is an item of.
    let block: Int
    /// Its lines in the source, without the line break after the last.
    let source: Range<String.Index>
    /// The columns its first line is indented by.
    let indent: Int

    var isItem: Bool {
        if case .item = kind { return true }
        return false
    }
}

/// What the long-press menu of a part copies. `nil` is an entry the menu
/// leaves out, because it doesn't apply or would copy the same as another.
struct MarkdownCopyChoices: Equatable {
    /// The part itself, ready to paste: a quote without its `>` marks, code
    /// without its fences, a list item without its marker, a heading without
    /// its `#`.
    var part: String
    /// The list the item is in, as in the source.
    var list: String?
    /// The section the part is in, with its heading, as in the source.
    var section: String?
    /// The whole text, as in the source.
    var message: String?
}

/// A text's Markdown, parsed (`MarkdownContent.parse`): its blocks for the
/// views, and its parts for copying. The sections are worked out the first
/// time a menu opens, not when the text is laid out.
final class MarkdownDocument {
    let raw: String
    let blocks: [MarkdownBlock]
    /// In the order of the source; every line that isn't blank is in one.
    let parts: [MarkdownPart]
    /// Each block's first part (a list's first item).
    let firstPart: [Int]
    private lazy var outline = MarkdownOutline(blocks: blocks, parts: parts)

    init(raw: String, blocks: [MarkdownBlock], parts: [MarkdownPart]) {
        self.raw = raw
        self.blocks = blocks
        self.parts = parts
        var first: [Int] = []
        for (index, part) in parts.enumerated() where part.block == first.count { first.append(index) }
        firstPart = first
    }

    func copyChoices(for part: Int) -> MarkdownCopyChoices {
        let whole = outline.withoutOuterRules(parts.indices)
        let list = outline.list(of: part)
        let section = outline.section(of: part)
        // One block, or one list and nothing else: Copy, or Copy List, is
        // already everything.
        let isOneBlock = whole.count <= 1 || (list == whole && parts[whole].allSatisfy(\.isItem))
        var choices = MarkdownCopyChoices(part: text(of: part))
        if !isOneBlock { choices.message = source(of: parts.indices) }
        if let list, isOneBlock || list != whole { choices.list = source(of: list) }
        if section != part..<(part + 1), section != list, section != whole { choices.section = source(of: section) }
        return choices
    }

    /// The source of a run of parts, as it came.
    private func source(of range: Range<Int>) -> String {
        guard let first = range.first, let last = range.last else { return "" }
        return MarkdownSource.withoutBlankEnds(raw[parts[first].source.lowerBound..<parts[last].source.upperBound])
    }

    /// One part, without the marks that only mean something in Markdown and
    /// without the indentation it has under a list item.
    private func text(of index: Int) -> String {
        let part = parts[index]
        let source = raw[part.source]
        switch part.kind {
        case .paragraph, .table, .rule:
            return MarkdownSource.withoutBlankEnds(MarkdownSource.withoutSharedIndent(source)[...])
        case .heading:
            let line = source.trimmingCharacters(in: .whitespaces)
            return MarkdownContent.heading(line)?.1 ?? line
        case .item:
            let line = source.trimmingCharacters(in: .whitespaces)
            let content = MarkdownContent.bulletContent(line) ?? MarkdownContent.orderedContent(line)?.1 ?? line
            return content.trimmingCharacters(in: .whitespaces)
        case .quote:
            let lines = MarkdownSource.lines(of: source).map { range -> Substring in
                var line = source[range].drop { $0 == " " || $0 == "\t" }
                if line.first == ">" { line.removeFirst() }
                if line.first == " " { line.removeFirst() }
                return line
            }
            return MarkdownSource.withoutBlankEnds(lines.joined(separator: "\n")[...])
        case .code:
            guard case .code(_, let code) = blocks[part.block] else { return String(source) }
            return MarkdownSource.withoutBlankEnds(code[...])
        }
    }
}

/// Lines of Markdown source. They end at `\n` or `\r\n`.
enum MarkdownSource {
    /// Each line's place in `text`, without its line break.
    static func lines(of text: Substring) -> [Range<String.Index>] {
        var lines: [Range<String.Index>] = []
        let bytes = text.utf8
        var start = bytes.startIndex
        func add(upTo end: String.Index) {
            let last = end > start ? bytes.index(before: end) : end
            lines.append(start..<(last < end && bytes[last] == 0x0D ? last : end))
        }
        while let lineBreak = bytes[start...].firstIndex(of: 0x0A) {
            add(upTo: lineBreak)
            start = bytes.index(after: lineBreak)
        }
        add(upTo: bytes.endIndex)
        return lines
    }

    /// The columns a line is indented by (a tab goes to the next fourth).
    static func indent(of line: Substring) -> Int {
        var columns = 0
        for byte in line.utf8 {
            switch byte {
            case 0x20: columns += 1
            case 0x09: columns += 4 - columns % 4
            default: return columns
            }
        }
        return columns
    }

    /// `text` without the blank lines before and after it.
    static func withoutBlankEnds(_ text: Substring) -> String {
        let filled = lines(of: text).filter { range in
            !text[range].allSatisfy(\.isWhitespace)
        }
        guard let first = filled.first, let last = filled.last else { return "" }
        return String(text[first.lowerBound..<last.upperBound])
    }

    /// `text` without the spaces that every line starts with, as a paragraph
    /// under a list item has them.
    static func withoutSharedIndent(_ text: Substring) -> String {
        let lines = lines(of: text)
        let shared = lines.map { range in text[range].prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        guard shared > 0 else { return String(text) }
        return lines.map { text[$0].dropFirst(shared) }.joined(separator: "\n")
    }
}

/// Which parts make a list and which a section.
///
/// A section starts at:
/// - a heading, and runs to the next heading of the same or a higher level;
/// - a paragraph that is bold, or whose first line is (`**1. For Dana**`,
///   which agents write as a heading), one level under the headings;
/// - a rule (`---`), which ends every section before it and isn't part of
///   the one after it;
/// - a list item with content of its own under it: indented under it, or, in
///   a numbered list, anything up to the next number. An item with nothing
///   but further bullets under a bullet is not a section, or every nested
///   list would hide the section around it.
///
/// What comes before the first of these is a section too. Sections nest, and
/// a part belongs to the innermost.
struct MarkdownOutline {
    private let parts: [MarkdownPart]
    private let isBold: [Bool]
    /// For a list item, the end of it and its own content.
    private var itemEnd: [Int]
    /// The innermost item that is a section and holds the part (the item
    /// itself included).
    private var item: [Int?]
    /// The list each block is, or is a piece of: an item's own content, or
    /// just a blank line, splits a list into several blocks.
    private var listOfBlock: [Int: Int] = [:]
    private var lists: [(range: Range<Int>, items: Int)] = []

    /// The level under the six of the headings.
    private static let boldLevel = 7

    init(blocks: [MarkdownBlock], parts: [MarkdownPart]) {
        self.parts = parts
        isBold = parts.map { part in
            guard part.kind == .paragraph, case .paragraph(let content) = blocks[part.block] else { return false }
            return Self.startsBold(content.text)
        }
        itemEnd = parts.indices.map { $0 + 1 }
        item = Array(repeating: nil, count: parts.count)
        readItems()
        nestItems()
    }

    // MARK: - Asking

    /// The list `part` is an item of, if it has more than one item.
    func list(of part: Int) -> Range<Int>? {
        guard parts[part].isItem, let list = listOfBlock[parts[part].block], lists[list].items > 1 else { return nil }
        return withoutOuterRules(lists[list].range)
    }

    /// The innermost section `part` is in.
    func section(of part: Int) -> Range<Int> { withoutOuterRules(sectionWithRules(of: part)) }

    private func sectionWithRules(of part: Int) -> Range<Int> {
        let holder = item[part]
        let bounds = holder.map { $0..<itemEnd[$0] } ?? parts.indices
        // The heading or rule before it, if it isn't inside another item.
        if let divider = (bounds.lowerBound...part).last(where: { divides($0, in: holder) }) {
            if let level = level(of: divider) {
                let end = ((divider + 1)..<bounds.upperBound).first { next in
                    divides(next, in: holder) && (self.level(of: next) ?? 0) <= level
                }
                return divider..<(end ?? bounds.upperBound)
            }
            if holder == nil {
                return (divider + 1)..<nextDivider(after: part, in: bounds)
            }
        }
        // Under an item, but under no heading in it: the item's.
        if holder != nil { return bounds }
        return bounds.lowerBound..<nextDivider(after: part, in: bounds)
    }

    /// `range` without rules at either end.
    func withoutOuterRules(_ range: Range<Int>) -> Range<Int> {
        guard let first = range.first(where: { parts[$0].kind != .rule }),
              let last = range.last(where: { parts[$0].kind != .rule }) else { return range.lowerBound..<range.lowerBound }
        return first..<(last + 1)
    }

    private func nextDivider(after part: Int, in bounds: Range<Int>) -> Int {
        ((part + 1)..<bounds.upperBound).first { divides($0, in: nil) } ?? bounds.upperBound
    }

    /// Whether a heading, a bold line or a rule divides `holder` (the whole
    /// text for `nil`), rather than an item inside it.
    private func divides(_ part: Int, in holder: Int?) -> Bool {
        item[part] == holder && (parts[part].kind == .rule || level(of: part) != nil)
    }

    private func level(of part: Int) -> Int? {
        if case .heading(let level) = parts[part].kind { return level }
        return isBold[part] ? Self.boldLevel : nil
    }

    // MARK: - Lists

    /// Finds the end of every list item's own content, and which blocks are
    /// one list.
    private mutating func readItems() {
        // Per item: the item before it in its list, whether content that
        // isn't indented follows it, and whether bold lines are above it in
        // the outline.
        var previous: [Int: Int] = [:]
        var hasOpenContent: Set<Int> = []
        var isUnderBold: Set<Int> = []
        var boldSeen = false

        for index in parts.indices {
            let part = parts[index]
            switch part.kind {
            case .heading, .rule: boldSeen = false
            case .paragraph: if isBold[index] { boldSeen = true }
            default: break
            }
            guard case .item(let number) = part.kind else { continue }

            // Bold lines before the first item head the list; the ones after
            // it (`**Pros**` under each of three options) are its content.
            let underBold = previous[index].map(isUnderBold.contains) ?? boldSeen
            if underBold { isUnderBold.insert(index) }

            var end = index + 1
            while end < parts.count, isUnder(end, item: index) { end += 1 }
            var next: Int?
            if end < parts.count, isSibling(end, of: index) {
                next = end
            } else if let number {
                let stop = stopOfOpenContent(of: index, from: end, underBold: underBold, nextNumber: number + 1)
                if stop.isNext {
                    next = stop.index
                    end = stop.index
                    hasOpenContent.insert(index)
                } else if let before = previous[index], hasOpenContent.contains(before) {
                    // The last item, in a list whose items' content isn't
                    // indented: nothing marks where it ends.
                    end = stopOfOpenContent(of: index, from: end, underBold: underBold, nextNumber: nil).index
                }
            }
            itemEnd[index] = end

            let list: Int
            if let known = listOfBlock[part.block] {
                list = known
            } else {
                list = lists.count
                lists.append((range: index..<end, items: 0))
                listOfBlock[part.block] = list
            }
            lists[list].range = lists[list].range.lowerBound..<max(lists[list].range.upperBound, end)
            lists[list].items += 1
            if let next {
                previous[next] = index
                if listOfBlock[parts[next].block] == nil { listOfBlock[parts[next].block] = list }
            }
        }
    }

    /// Whether `part` is indented under `item`.
    private func isUnder(_ part: Int, item: Int) -> Bool {
        parts[part].indent >= parts[item].indent + 2
    }

    /// Whether `part` is an item of the same kind, at the same indentation.
    private func isSibling(_ part: Int, of item: Int) -> Bool {
        guard case .item(let a) = parts[part].kind, case .item(let b) = parts[item].kind else { return false }
        return (a == nil) == (b == nil) && abs(parts[part].indent - parts[item].indent) <= 1
    }

    /// Where content that isn't indented under numbered `item` ends: at the
    /// item numbered `nextNumber` (`isNext`), or else at a heading, a rule, a
    /// bold line above the list, or another list's first item.
    private func stopOfOpenContent(of item: Int, from start: Int, underBold: Bool,
                                   nextNumber: Int?) -> (index: Int, isNext: Bool) {
        for index in start..<parts.count where !isUnder(index, item: item) {
            let part = parts[index]
            // Out of the item this one is under.
            if part.indent + 1 < parts[item].indent { return (index, false) }
            switch part.kind {
            case .heading, .rule:
                return (index, false)
            case .paragraph where isBold[index] && underBold:
                return (index, false)
            case .item(let number?) where parts[index - 1].block != part.block:
                if number == nextNumber { return (index, true) }
                // A list of several lines that counts from 1 is content.
                let isWholeList = index + 1 < parts.count && parts[index + 1].block == part.block
                if number != 1 || !isWholeList { return (index, false) }
            default:
                continue
            }
        }
        return (parts.count, false)
    }

    /// Notes, for every part, the innermost item that is a section and holds it.
    private mutating func nestItems() {
        for index in parts.indices {
            guard case .item(let number) = parts[index].kind, itemEnd[index] > index + 1 else { continue }
            let content = parts[(index + 1)..<itemEnd[index]]
            guard number != nil || content.contains(where: { !$0.isItem }) else { continue }
            if let holder = item[index] { itemEnd[index] = min(itemEnd[index], itemEnd[holder]) }
            for held in index..<itemEnd[index] { item[held] = index }
        }
    }

    // MARK: - Bold lines

    /// Whether the first line of `text` is all bold, but for punctuation or an
    /// emoji beside it (`**For Dana**:`).
    private static func startsBold(_ text: AttributedString) -> Bool {
        var hasWords = false
        for run in text.runs {
            let characters = text[run.range].characters
            let line = characters.prefix { !$0.isNewline }
            if line.contains(where: { $0.isLetter || $0.isNumber }) {
                guard run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true else { return false }
                hasWords = true
            }
            if line.count < characters.count { break }
        }
        return hasWords
    }
}
