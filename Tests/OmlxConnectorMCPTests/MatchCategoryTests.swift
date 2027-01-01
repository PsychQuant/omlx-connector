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

    func testScriptsWithoutSpacesStillMatchInsideAPhrase() {
        XCTAssertEqual(match("分類是錯誤回報。", ["錯誤回報", "功能請求"]), "錯誤回報")
        XCTAssertEqual(match("這是bug沒錯", ["bug", "feature"]), "bug")
    }

    func testALabelThatEndsInASymbolMatches() {
        XCTAssertEqual(match("The answer is C++", ["C++", "Rust"]), "C++")
    }
}
