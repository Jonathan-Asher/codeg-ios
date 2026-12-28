import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// A long press on a part of a reply: what Copy, Copy List, Copy Section and
/// Copy Whole Message put on the pasteboard, and which of them are offered.
@MainActor
final class MarkdownPartsTests: XCTestCase {
    /// The menu of the part whose source holds `needle`.
    private func press(_ needle: String, in raw: String, file: StaticString = #filePath,
                       line: UInt = #line) throws -> MarkdownCopyChoices {
        let document = MarkdownContent.parse(raw)
        let part = try XCTUnwrap(document.parts.firstIndex { raw[$0.source].contains(needle) },
                                 "“\(needle)” is in no part", file: file, line: line)
        return document.copyChoices(for: part)
    }

    // MARK: - Headings

    private let headings = """
        Two notes before the parts.

        # Release

        The build passed.

        ## iPhone

        It is on TestFlight.

        ### Known issues

        The widget is late.

        ## Mac

        Not signed yet.

        # Later

        Nothing planned.
        """

    func testASectionRunsToTheNextHeadingOfItsLevelOrHigher() throws {
        let nested = try press("The widget", in: headings)
        XCTAssertEqual(nested.part, "The widget is late.")
        XCTAssertNil(nested.list)
        XCTAssertEqual(nested.section, "### Known issues\n\nThe widget is late.")
        XCTAssertEqual(nested.message, headings)

        XCTAssertEqual(try press("It is on", in: headings).section,
                       "## iPhone\n\nIt is on TestFlight.\n\n### Known issues\n\nThe widget is late.",
                       "with the smaller headings under it")
        XCTAssertEqual(try press("The build", in: headings).section?.hasSuffix("Not signed yet."), true)
        XCTAssertEqual(try press("Nothing", in: headings).section, "# Later\n\nNothing planned.")
    }

    func testAHeadingCopiesWithoutItsHashesAndHasItsSection() throws {
        let mac = try press("## Mac", in: headings)
        XCTAssertEqual(mac.part, "Mac")
        XCTAssertEqual(mac.section, "## Mac\n\nNot signed yet.")
        XCTAssertEqual(try press("Dana", in: "### **For Dana**\n\nHi").part, "**For Dana**")
    }

    func testTheTextBeforeTheFirstHeadingIsASection() throws {
        let raw = "One.\n\nTwo.\n\n## Three\n\nFour."
        XCTAssertEqual(try press("One", in: raw).section, "One.\n\nTwo.")
        XCTAssertNil(try press("Two notes", in: headings).section, "it is only the pressed paragraph")
    }

    func testASectionThatIsTheWholeTextIsNotOffered() throws {
        let raw = "# Title\n\nOne.\n\n## Two\n\nThree."
        XCTAssertNil(try press("One", in: raw).section)
        XCTAssertEqual(try press("One", in: raw).message, raw)
        XCTAssertEqual(try press("Three", in: raw).section, "## Two\n\nThree.")
        XCTAssertNil(try press("One", in: "One.\n\nTwo.").section, "no sections")
    }

    // MARK: - Rules

    func testARuleEndsASectionAndIsInNone() throws {
        let raw = "Hi Dana.\n\nSee you.\n\n---\n\nHi Avi.\n\nThanks.\n\n***\n\nHi Noa."
        XCTAssertEqual(try press("Dana", in: raw).section, "Hi Dana.\n\nSee you.")
        XCTAssertEqual(try press("Thanks", in: raw).section, "Hi Avi.\n\nThanks.")
        XCTAssertNil(try press("Noa", in: raw).section, "it is only the pressed paragraph")
        XCTAssertEqual(try press("Noa", in: raw).message, raw)
    }

    func testARuleEndsAHeadingsSection() throws {
        let raw = "# Messages\n\nTwo of them.\n\n---\n\n## Dana\n\nHi.\n\n---\n\nShall I send them?"
        XCTAssertEqual(try press("Two of", in: raw).section, "# Messages\n\nTwo of them.")
        XCTAssertEqual(try press("Hi.", in: raw).section, "## Dana\n\nHi.")
        XCTAssertNil(try press("Shall", in: raw).section)
    }

    func testRulesAtTheEndsAreNotSections() throws {
        let raw = "---\n\nOne.\n\nTwo.\n\n---"
        XCTAssertNil(try press("One", in: raw).section)
        XCTAssertEqual(try press("One", in: raw).message, raw)
        XCTAssertNil(try press("One", in: "---\n\nOne.\n").message, "one block")
    }

    // MARK: - Bold lines

    func testABoldParagraphStartsASection() throws {
        let raw = """
            Here they are.

            **1. For Dana**

            Hi Dana, the build is **ready**.

            > Can you test it?

            **2. For Avi**:

            Hi Avi.

            ## Notes

            None.
            """
        XCTAssertEqual(try press("Hi Dana", in: raw).section,
                       "**1. For Dana**\n\nHi Dana, the build is **ready**.\n\n> Can you test it?")
        XCTAssertEqual(try press("For Dana", in: raw).section, try press("Can you", in: raw).section)
        XCTAssertEqual(try press("Hi Avi", in: raw).section, "**2. For Avi**:\n\nHi Avi.",
                       "a colon outside the bold is still a heading, and a real heading ends it")
        XCTAssertNil(try press("Here they", in: raw).section)
    }

    func testABoldFirstLineStartsASection() throws {
        let raw = "**For Dana**\nHi Dana.\n\nSee you.\n\n**For Avi**\nHi Avi."
        XCTAssertEqual(try press("See you", in: raw).section, "**For Dana**\nHi Dana.\n\nSee you.")
        XCTAssertEqual(try press("Hi Dana", in: raw).part, "**For Dana**\nHi Dana.")
        XCTAssertNil(try press("Hi Avi", in: raw).section)
    }

    func testBoldWordsInASentenceStartNothing() throws {
        let raw = "**Note:** one thing.\n\nAnother.\n\nThe **last** one."
        XCTAssertNil(try press("Another", in: raw).section)
    }

    // MARK: - Numbered items with content

    private let numbered = """
        Three drafts:

        1. For Dana

        Hi Dana, the build is ready.

        > Can you test it today?

        2. For Avi

        Hi Avi.

        3. For Noa

        Hi Noa, thanks.
        """

    func testANumberedItemWithContentIsASection() throws {
        let dana = "1. For Dana\n\nHi Dana, the build is ready.\n\n> Can you test it today?"
        XCTAssertEqual(try press("Hi Dana", in: numbered).section, dana)
        XCTAssertNil(try press("Hi Dana", in: numbered).list, "not an item")
        let item = try press("For Dana", in: numbered)
        XCTAssertEqual(item.part, "For Dana")
        XCTAssertEqual(item.section, dana)
        XCTAssertEqual(item.list, String(numbered.dropFirst("Three drafts:\n\n".count)), "the list with what is in it")
        XCTAssertEqual(item.message, numbered)
        XCTAssertEqual(try press("Hi Noa", in: numbered).section, "3. For Noa\n\nHi Noa, thanks.",
                       "the last item, whose content nothing ends")
        XCTAssertNil(try press("Three drafts", in: numbered).section)
    }

    func testIndentedContentEndsWithItsIndentation() throws {
        let raw = """
            1. For Dana

               Hi Dana,
               the build is ready.

               > Can you test it?

            2. For Avi

               Hi Avi.

            Shall I send them?
            """
        let dana = try press("Hi Dana", in: raw)
        XCTAssertEqual(dana.part, "Hi Dana,\nthe build is ready.", "without the item's indentation")
        XCTAssertEqual(dana.section, "1. For Dana\n\n   Hi Dana,\n   the build is ready.\n\n   > Can you test it?")
        XCTAssertEqual(try press("Can you", in: raw).part, "Can you test it?")
        XCTAssertEqual(try press("Hi Avi", in: raw).section, "2. For Avi\n\n   Hi Avi.")
        XCTAssertEqual(try press("For Avi", in: raw).list?.hasSuffix("Hi Avi."), true, "the question isn't in the list")
    }

    func testBoldLinesUnderANumberedItemAreInsideIt() throws {
        let raw = """
            1. Keep it

            **Pros**

            Cheap.

            **Cons**

            Slow.

            2. Replace it

            **Pros**

            Fast.
            """
        XCTAssertEqual(try press("Cheap", in: raw).section, "**Pros**\n\nCheap.")
        XCTAssertEqual(try press("Slow", in: raw).section, "**Cons**\n\nSlow.")
        XCTAssertEqual(try press("Keep it", in: raw).section, "1. Keep it\n\n**Pros**\n\nCheap.\n\n**Cons**\n\nSlow.")
    }

    func testANumberedListUnderBoldLinesDoesNotRunPastThem() throws {
        let raw = "**First week**\n\n1. Plan\n2. Build\n\n**Second week**\n\n3. Test\n4. Ship"
        XCTAssertEqual(try press("Build", in: raw).section, "**First week**\n\n1. Plan\n2. Build")
        XCTAssertEqual(try press("Build", in: raw).list, "1. Plan\n2. Build")
        XCTAssertEqual(try press("Test", in: raw).section, "**Second week**\n\n3. Test\n4. Ship")
    }

    func testAnItemsOwnNumberedListIsItsContent() throws {
        let raw = "1. For Dana\n\nPlease:\n1. test\n2. reply\n\nThanks!\n\n2. For Avi\n\nHi."
        XCTAssertEqual(try press("Thanks", in: raw).section,
                       "1. For Dana\n\nPlease:\n1. test\n2. reply\n\nThanks!")
        XCTAssertEqual(try press("reply", in: raw).list, "1. test\n2. reply")
    }

    func testAListThatStartsAgainIsAnotherList() throws {
        let raw = "1. A\n\nOne.\n\n2. B\n\nTwo.\n\n1. C\n\nThree.\n\n2. D\n\nFour."
        XCTAssertEqual(try press("Two", in: raw).section, "2. B\n\nTwo.")
        XCTAssertEqual(try press("A", in: raw).list, "1. A\n\nOne.\n\n2. B\n\nTwo.")
        XCTAssertEqual(try press("Three", in: raw).section, "1. C\n\nThree.")
    }

    func testStepsWithBulletsUnderThem() throws {
        let raw = "Steps:\n\n1. Build\n   - on the Mac\n   - with the script\n2. Ship\n\nDone."
        let step = try press("Build", in: raw)
        XCTAssertEqual(step.section, "1. Build\n   - on the Mac\n   - with the script")
        XCTAssertEqual(step.list, "1. Build\n   - on the Mac\n   - with the script\n2. Ship")
        let bullet = try press("on the Mac", in: raw)
        XCTAssertEqual(bullet.part, "on the Mac")
        XCTAssertEqual(bullet.list, "   - on the Mac\n   - with the script", "the source as it is")
        XCTAssertNil(try press("Ship", in: raw).section)
    }

    // MARK: - Lists

    func testAPlainList() throws {
        let raw = "Buy:\n\n- milk\n- **bread**\n- eggs\n\nToday."
        let item = try press("bread", in: raw)
        XCTAssertEqual(item, MarkdownCopyChoices(part: "**bread**", list: "- milk\n- **bread**\n- eggs",
                                                 section: nil, message: raw))
        XCTAssertNil(try press("Today", in: raw).list)
        XCTAssertNil(try press("milk", in: "Buy:\n\n- milk").list, "a list of one item")
    }

    func testAListWithBlankLinesBetweenItsItemsIsOneList() throws {
        XCTAssertEqual(try press("b", in: "Order:\n\n1. a\n\n2. b\n\n3. c").list, "1. a\n\n2. b\n\n3. c")
        XCTAssertEqual(try press("b", in: "Order:\n\n1. a\n\n1. b\n\n1. c").list, "1. a\n\n1. b\n\n1. c")
        XCTAssertEqual(try press("b", in: "Order:\n\n- a\n\n- b\n\nAnd:\n\n- c\n\n- d").list, "- a\n\n- b")
        XCTAssertNil(try press("a", in: "- a\n\n1. b").list, "a bullet and a number are two lists")
    }

    func testAListInASectionOffersBoth() throws {
        let raw = "## Buy\n\n- milk\n- eggs\n\n## Call\n\n- Dana"
        let item = try press("eggs", in: raw)
        XCTAssertEqual(item.list, "- milk\n- eggs")
        XCTAssertEqual(item.section, "## Buy\n\n- milk\n- eggs")
        let alone = "One.\n\n---\n\n- milk\n- eggs"
        XCTAssertNil(try press("eggs", in: alone).section, "the section is the list")
        XCTAssertEqual(try press("eggs", in: alone).list, "- milk\n- eggs")
    }

    func testNestedBulletsStayInTheSectionAroundThem() throws {
        let raw = "## Dana\n\n- one\n  - inner\n- two\n\n## Avi\n\nHi."
        XCTAssertEqual(try press("inner", in: raw).section, "## Dana\n\n- one\n  - inner\n- two")
    }

    func testABulletWithContentIsASection() throws {
        let raw = "- **Dana**\n\n  > Hi Dana.\n\n- **Avi**\n\n  > Hi Avi.\n\nShall I send them?"
        XCTAssertEqual(try press("Hi Dana", in: raw).section, "- **Dana**\n\n  > Hi Dana.")
        XCTAssertEqual(try press("Hi Avi", in: raw).section, "- **Avi**\n\n  > Hi Avi.")
        XCTAssertEqual(try press("**Avi**", in: raw).list, "- **Dana**\n\n  > Hi Dana.\n\n- **Avi**\n\n  > Hi Avi.")
    }

    // MARK: - Quotes, code, tables

    func testAQuoteCopiesWithoutItsMarks() throws {
        let raw = "Send this:\n\n> Hi Dana,\n>\n> the [build](https://example.com) is ready.\n>   Thanks\n\nOK?"
        let quote = try press("build", in: raw)
        XCTAssertEqual(quote.part, "Hi Dana,\n\nthe [build](https://example.com) is ready.\n  Thanks")
        XCTAssertEqual(quote.message, raw)
        XCTAssertEqual(try press("inner", in: ">> inner\n>> more").part, "> inner\n> more", "a quote in a quote")
        XCTAssertEqual(try press("first", in: ">\n> first\n>").part, "first")
    }

    func testCodeCopiesWithoutItsFencesAndHidesWhatLooksLikeMarkdown() throws {
        let raw = """
            ## Script

            ```sh
            # Not a heading
            ---
            1. not an item

            > not a quote
            ```

            Run it.

            ## Next

            Nothing.
            """
        let code = try press("Not a heading", in: raw)
        XCTAssertEqual(code.part, "# Not a heading\n---\n1. not an item\n\n> not a quote")
        XCTAssertEqual(code.section, "## Script\n\n```sh\n# Not a heading\n---\n1. not an item\n\n> not a quote\n```\n\nRun it.")
        XCTAssertEqual(try press("Run it", in: raw).section, code.section)
        XCTAssertEqual(MarkdownContent.parse(raw).parts.count, 5)
        XCTAssertEqual(try press("open", in: "~~~\nopen\n").part, "open", "a fence that never closes")
    }

    func testATableCopiesAsItsSource() throws {
        let table = "| Name | Part |\n|---|:-:|\n| Dana | 1 |\n| Avi | 2 |"
        let pressed = try press("Dana", in: "Who:\n\n\(table)\n\nDone.")
        XCTAssertEqual(pressed.part, table)
        XCTAssertNil(pressed.list)
    }

    // MARK: - Hebrew

    func testHebrew() throws {
        let raw = """
            הנה ההודעות:

            **1. לדנה**

            היי דנה, הגרסה 1.4 מוכנה ב-TestFlight.

            > אפשר לבדוק היום?

            **2. לאבי**

            1. לבדוק
            2. לאשר
            """
        XCTAssertEqual(try press("היי דנה", in: raw).section,
                       "**1. לדנה**\n\nהיי דנה, הגרסה 1.4 מוכנה ב-TestFlight.\n\n> אפשר לבדוק היום?")
        XCTAssertEqual(try press("אפשר", in: raw).part, "אפשר לבדוק היום?")
        let item = try press("לאשר", in: raw)
        XCTAssertEqual(item.part, "לאשר")
        XCTAssertEqual(item.list, "1. לבדוק\n2. לאשר")
        XCTAssertEqual(item.section, "**2. לאבי**\n\n1. לבדוק\n2. לאשר")
    }

    // MARK: - One block, blank lines, line breaks

    func testATextOfOneBlockOffersOnlyCopy() throws {
        XCTAssertEqual(try press("Done", in: "\n\nDone.\n"), MarkdownCopyChoices(part: "Done."))
        XCTAssertEqual(try press("Hi", in: "> Hi"), MarkdownCopyChoices(part: "Hi"))
        XCTAssertEqual(try press("x", in: "```\nx\n```"), MarkdownCopyChoices(part: "x"))
        XCTAssertEqual(try press("a", in: "- a\n- b"), MarkdownCopyChoices(part: "a", list: "- a\n- b"))
        XCTAssertEqual(try press("a", in: "- a\n\n- b"), MarkdownCopyChoices(part: "a", list: "- a\n\n- b"),
                       "the same list with a blank line")
    }

    func testTheWholeTextHasNoBlankLinesAroundIt() throws {
        XCTAssertEqual(try press("One", in: "\n \nOne.\n\n\nTwo.\n\n").message, "One.\n\n\nTwo.")
    }

    func testWindowsLineBreaks() throws {
        let raw = "Intro.\r\n\r\n## Dana\r\n\r\nHi Dana,\r\nsee you.\r\n\r\n> Quote\r\n> more\r\n\r\n---\r\n\r\n```\r\ncode\r\n```\r\n\r\n- a\r\n- b\r\n"
        let document = MarkdownContent.parse(raw)
        XCTAssertEqual(document.parts.map(\.kind), [.paragraph, .heading(2), .paragraph, .quote, .rule, .code,
                                                    .item(number: nil), .item(number: nil)])
        XCTAssertEqual(try press("Hi Dana", in: raw).section,
                       "## Dana\r\n\r\nHi Dana,\r\nsee you.\r\n\r\n> Quote\r\n> more", "the source as it is")
        XCTAssertEqual(try press("Quote", in: raw).part, "Quote\nmore")
        XCTAssertEqual(try press("code", in: raw).part, "code")
        XCTAssertEqual(try press("- b", in: raw).part, "b")
        XCTAssertEqual(try press("- b", in: raw).list, "- a\r\n- b")
        guard case .heading(_, let title) = document.blocks[1] else { return XCTFail("no heading") }
        XCTAssertEqual(String(title.text.characters), "Dana", "and none of it shows in the text")
    }

    // MARK: - Together

    private var samples: [String] {
        [
            headings, numbered, MarkdownLayoutTimingTests.sixtyBlocks, FiveDrafts.reply, "",
            "- a\n  - b\n\n    c\n- d\n1. e\n   1. f\n\n\n   2. g\n\n2. h\n\ntext\n3. i",
            "1. a\n\n---\n\n2. b\n\n   # c\n\n   ---\n\n   d\n\n3. e\n\n**f**\n\n4. g\n\nh",
            "a\r\n\r\n| b | c |\r\n|---|---|\r\n| d | e |\r\n\r\n```\r\nf\r\n\r\ng",
            "\t- a\n\t\t> b\n99999999999. c\n٣. d\n#\n##e\n****\n** **",
            "a\n1. b\n\n   c\n\n   ---\n", "  - a\n- b\n\n  c\n\n   ---", "a\n\nb\r",
        ]
    }

    /// Every line that isn't blank is in one part, and the parts are in order.
    func testThePartsCoverTheSource() {
        for raw in samples {
            let document = MarkdownContent.parse(raw)
            var end = raw.startIndex
            for part in document.parts {
                XCTAssertGreaterThanOrEqual(part.source.lowerBound, end, raw)
                let skipped = raw[end..<part.source.lowerBound]
                XCTAssertTrue(skipped.allSatisfy(\.isWhitespace), "“\(skipped)” is in no part of: \(raw)")
                end = part.source.upperBound
            }
            XCTAssertTrue(raw[end...].allSatisfy(\.isWhitespace), raw)
            XCTAssertEqual(document.firstPart.count, document.blocks.count)
        }
    }

    /// Whatever is offered holds the pressed part, comes from the source and
    /// is offered once.
    func testEveryChoiceIsAPieceOfTheSource() {
        for raw in samples {
            let document = MarkdownContent.parse(raw)
            for index in document.parts.indices where document.parts[index].kind != .rule {
                let source = MarkdownSource.withoutBlankEnds(raw[document.parts[index].source])
                let choices = document.copyChoices(for: index)
                let wider = [choices.list, choices.section, choices.message].compactMap { $0 }
                for text in wider {
                    XCTAssertTrue(raw.contains(text), text)
                    XCTAssertTrue(text.contains(source.trimmingCharacters(in: .whitespaces)), "“\(source)” in “\(text)”")
                    XCTAssertEqual(text, MarkdownSource.withoutBlankEnds(text[...]))
                }
                XCTAssertEqual(Set(wider).count, wider.count, "two entries copy the same: \(wider)")
            }
        }
    }
}

/// A reply with five drafts in it, for the tests and the screenshots.
enum FiveDrafts {
    static let reply = """
        Here are the five messages, one for each person.

        **1. For Dana**

        Hi Dana, the new build is on [TestFlight](https://testflight.apple.com). Could you try the search today?

        **2. For Avi**

        > Hi Avi, the invoice went out this morning. Tell me if it doesn't arrive by Thursday.

        **3. לנועה**

        היי נועה, הפגישה עברה ליום שלישי ב-10:00. אפשר להביא:

        - את המצגת המעודכנת
        - את רשימת השאלות ל-Dana

        **4. For Tom**

        1. Restart the server
        2. Run the script below

        ```sh
        # Checks the backup
        ./check.sh --all
        ```

        **5. For Maya**

        | Day | Room |
        |---|---|
        | Monday | 4 |
        | Tuesday | 7 |

        Which one suits you?
        """
}
