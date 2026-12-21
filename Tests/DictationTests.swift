import XCTest
@testable import PunchMark

final class DictationTests: XCTestCase {
    func testAppendPreservesTypedTextAndSpacing() {
        XCTAssertEqual(DictationDraft(note: "Wall 2", transcript: "  needs paint.\n", limit: 19).combined,
                       "Wall 2 needs paint.")
        XCTAssertEqual(DictationDraft(note: "Check:\n", transcript: "seal", limit: 11).combined,
                       "Check:\nseal")
        XCTAssertEqual(DictationDraft(note: "", transcript: "  Trim  ", limit: 4).combined, "Trim")
    }

    func testLengthIncludesSeparatorAndDoesNotTruncateWords() {
        let draft = DictationDraft(note: "Room", transcript: "12", limit: 6)
        XCTAssertEqual(draft.available, 1)
        XCTAssertEqual(draft.addition, "12")
        XCTAssertNil(draft.combined)
        XCTAssertNil(DictationDraft(note: "Room", transcript: "12", limit: 3).combined)
        XCTAssertNil(DictationDraft(note: "Room", transcript: " \n", limit: 500).combined)
    }

    func testUsesGraphemeLimitsAndRechecksCurrentNote() {
        XCTAssertEqual(DictationDraft(note: "🔧", transcript: "ok", limit: 4).combined, "🔧 ok")
        XCTAssertNil(DictationDraft(note: "🔧 x", transcript: "ok", limit: 4).combined)
        XCTAssertEqual(DictationDraft(note: "🔧 ", transcript: "ok", limit: 4).combined, "🔧 ok")
    }
}
