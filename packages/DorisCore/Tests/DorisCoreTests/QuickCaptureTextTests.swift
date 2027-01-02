import XCTest
@testable import DorisCore

final class QuickCaptureTextTests: XCTestCase {
    private func check(_ raw: String, _ title: String, _ body: String, line: UInt = #line) {
        let r = QuickCaptureText.split(raw)
        XCTAssertEqual(r.title, title, line: line)
        XCTAssertEqual(r.body, body, line: line)
    }

    func testShortTextIsJustATitle() {
        check("  买牛奶 \n", "买牛奶", "")
        check(" \n ", "", "")
    }

    func testLinesUnderTheFirstBecomeContent() {
        check("周末计划\n\n- 爬山\n- 洗车\n", "周末计划", "- 爬山\n- 洗车")
    }

    func testLongDictationTitlesWithItsFirstSentenceAndKeepsEverything() {
        let text = "给项目页加一个灵感入口。可以从操作按钮直接进来，说完就存，晚上再统一整理，把有用的挪进对应的项目里面去。"
        check(text, "给项目页加一个灵感入口", text)
        let question = "能不能把周报自动化？每周五下午从已完成的待办里面挑出重点，然后按照项目分组整理成一段话，我改两句就能发。"
        check(question, "能不能把周报自动化？", question)
    }

    func testDotInsideANumberIsNotASentenceEnd() {
        let text = "Ship version 3.5 to testers. Then write the notes and tell everyone in the group about it."
        check(text, "Ship version 3.5 to testers", text)
    }

    func testLongSentenceIsCut() {
        let text = String(repeating: "长", count: 60)
        check(text, String(repeating: "长", count: 40) + "…", text)
    }
}
