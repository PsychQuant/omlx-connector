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
        XCTAssertEqual(match("I know nothing but yes", ["no", "yes"]), "yes")
    }

    // spectra-scenario: answer-to-category / The model denies a category / replies that deny one
    func testADeniedLabelIsNoAnswer() {
        let kinds = ["complaint", "question", "praise"]
        for reply in [
            "Not a question, these are complaints.", "Not bugs. This isn't a question.", "It isn’t a question", "Neither question nor praised",
            "I do not think that this is a \"question\"", "not **question**", "Category: not a question", "Das ist keine question",
        ] { XCTAssertNil(match(reply, kinds), reply) }
        for (reply, labels) in [
            ("不是", ["是", "否"]), ("不對", ["對", "錯"]), ("不对。", ["对", "错"]), ("這不是垃圾郵件", ["垃圾郵件", "正常"]),
            ("並非「垃圾郵件」", ["垃圾郵件", "正常"]), ("これはスパムではない", ["スパム", "普通"]), ("スパムじゃないです", ["スパム", "普通"]),
            ("이것은 스팸이 아닙니다", ["스팸", "정상"]),
        ] { XCTAssertNil(match(reply, labels), reply) }
    }

    func testADenialElsewhereDoesNotCount() {
        XCTAssertEqual(match("No, this is a question", ["question", "praise"]), "question")
        XCTAssertEqual(match("question (I could not find any praised thing)", ["question", "praise"]), "question")
        XCTAssertEqual(match("It is a question. Not sure, though.", ["question", "praise"]), "question")
        XCTAssertEqual(match("A notable question", ["question", "praise"]), "question")
        XCTAssertEqual(match("非常可能是垃圾郵件", ["垃圾郵件", "正常"]), "垃圾郵件")
        XCTAssertEqual(match("毫無疑問是垃圾郵件", ["垃圾郵件", "正常"]), "垃圾郵件")
        XCTAssertEqual(match("沒錯，是垃圾郵件", ["垃圾郵件", "正常"]), "垃圾郵件")
        XCTAssertEqual(match("Category: not spam", ["spam", "not spam"]), "not spam")
        XCTAssertEqual(match("判斷為不是", ["是", "不是"]), "不是")
        XCTAssertEqual(match("The answer is no", ["yes", "no"]), "no")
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
