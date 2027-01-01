import XCTest

@testable import OmlxConnectorMCP

/// How `local_classify` reads the model's reply.
final class MatchCategoryTests: XCTestCase {

    private func match(_ reply: String, _ categories: [String]) -> String? {
        OmlxConnectorServer.matchCategory(reply, in: categories)
    }

    func testABareOrDecoratedLabelMatches() {
        XCTAssertEqual(match("bug", ["bug", "feature"]), "bug")
        XCTAssertEqual(match("**Bug**.", ["bug", "feature"]), "bug")
        XCTAssertEqual(match("Category: bug.", ["bug", "feature"]), "bug")
    }

    func testALabelInsideAnotherWordDoesNotMatch() {
        // Round 7: labels were looked up as substrings, so a refusal became the shortest label.
        XCTAssertNil(match("I cannot say.", ["yes", "no"]))
        XCTAssertNil(match("This is debugging output", ["bug", "feature"]))
        XCTAssertEqual(match("It knows nothing, so: no", ["yes", "no"]), "no", "a later whole word still counts")
    }

    func testTwoLabelsAreNoAnswer() {
        XCTAssertNil(match("not a bug, a feature", ["bug", "feature"]))
        XCTAssertEqual(match("bug report", ["bug", "bug report"]), "bug report")
    }

    func testALabelInsideALongerOneIsNamedOnlyWhenItStandsAlone() {
        // Round 8: each of these came back as the rejected label, with `matched: true`.
        XCTAssertNil(match("The answer is valid. It is not invalid.", ["valid", "invalid"]))
        XCTAssertNil(match("It is a bug, not a bug report", ["bug", "bug report"]))
        XCTAssertNil(match("相關，不是不相關", ["相關", "不相關"]))
        XCTAssertEqual(match("This one is invalid, I think", ["valid", "invalid"]), "invalid")
        XCTAssertEqual(match("It is a Bug Report, I think", ["bug", "bug report"]), "bug report")
        XCTAssertEqual(match("判斷為不相關", ["相關", "不相關"]), "不相關")
        XCTAssertNil(match("Category: feature requests.", ["feature", "feature request"]))
        XCTAssertNil(match("Not a bug. These are feature requests.", ["bug", "feature", "feature request"]),
                     "the rejected label must not win because the other two are unclear")
        XCTAssertEqual(match("This is an invalid request.", ["request", "valid request", "invalid request"]),
                       "invalid request")
        XCTAssertEqual(match("I cannot say yes", ["no", "yes"]), "yes")
    }

    func testTheClosestSpellingWins() {
        XCTAssertEqual(match("!", ["?", "!"]), "!")
        XCTAssertEqual(match("bug!", ["bug", "bug!"]), "bug!")
        XCTAssertEqual(match("Bug", ["bug", "Bug"]), "Bug")
        XCTAssertEqual(match("Bug.", ["bug", "Bug"]), "Bug")
        XCTAssertEqual(match("Category: Bug", ["bug", "Bug"]), "Bug")
        XCTAssertEqual(match("Category: bug", ["bug", "bug"]), "bug")
        XCTAssertNil(match("...", ["?", "!"]))
        XCTAssertEqual(match("Yes!", ["yes", "yes!"]), "yes!")
        XCTAssertEqual(match("**bug!**", ["bug", "bug!"]), "bug!")
        XCTAssertEqual(match("`.NET`", ["NET", ".NET"]), ".NET")
    }

    func testScriptsWithoutSpacesStillMatchInsideAPhrase() {
        XCTAssertEqual(match("分類是錯誤回報。", ["錯誤回報", "功能請求"]), "錯誤回報")
        XCTAssertEqual(match("これはバグです", ["バグ", "要望"]), "バグ")
        XCTAssertEqual(match("นี่คือบั๊กครับ", ["บั๊ก", "คำขอ"]), "บั๊ก")
        XCTAssertEqual(match("這是bug沒錯", ["bug", "feature"]), "bug")
        XCTAssertEqual(match("이것은 버그입니다", ["버그", "기능"]), "버그", "Korean adds its endings to the word")
    }

    func testALabelThatEndsInASymbolMatches() {
        XCTAssertEqual(match("The answer is C++", ["C++", "Rust"]), "C++")
        XCTAssertEqual(match("It is C++17 code", ["C++", "Rust"]), "C++", "a symbol does not join words")
        XCTAssertEqual(match("use x.NET here", [".NET", "Rust"]), ".NET")
        XCTAssertEqual(match("I would say BUG here", ["bug", "feature"]), "bug")
    }
}
