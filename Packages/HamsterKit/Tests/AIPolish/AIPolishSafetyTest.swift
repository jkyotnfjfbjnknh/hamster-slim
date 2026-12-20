import Foundation
import XCTest

@testable import HamsterKit

final class AIPolishSafetyTest: XCTestCase {
  func testContainsHanCharacter() {
    XCTAssertTrue(AIPolishRules.containsHanCharacter("今天下午开会"))
    XCTAssertTrue(AIPolishRules.containsHanCharacter("明天 10:30 开 Google Meet"))
    XCTAssertTrue(AIPolishRules.containsHanCharacter("繁體中文"))
    XCTAssertTrue(AIPolishRules.containsHanCharacter("𠀀"))
    XCTAssertFalse(AIPolishRules.containsHanCharacter("hello world!"))
    XCTAssertFalse(AIPolishRules.containsHanCharacter("1234567890123"))
    XCTAssertFalse(AIPolishRules.containsHanCharacter("😀😀😀😀😀"))
    XCTAssertFalse(AIPolishRules.containsHanCharacter(""))
  }

  func testValidateRequestTextRejectsNonChineseAndShortText() {
    XCTAssertNoThrow(try AIPolishRules.validateRequestText("今天下午两点我们一起去开会。"))
    XCTAssertNoThrow(try AIPolishRules.validateRequestText("明天上午 10 点开 Google Meet 会议"))
    XCTAssertThrowsError(try AIPolishRules.validateRequestText("hello world!")) { error in
      XCTAssertEqual(error as? AIPolishError, .chineseRequired)
    }
    XCTAssertThrowsError(try AIPolishRules.validateRequestText("中文太短")) { error in
      XCTAssertEqual(error as? AIPolishError, .notEnoughText)
    }
  }

  func testResultParsingRejectsInvisibleOnlyResults() throws {
    for value in [
      " ",
      "      ",
      "\n\n",
      "\r\n\t",
      "　　",
      "\u{200B}",
      "\u{FEFF}",
    ] {
      let data = try JSONSerialization.data(withJSONObject: ["result": value])
      XCTAssertThrowsError(try AIPolishRules.parseResult(from: data)) { error in
        XCTAssertEqual(error as? AIPolishError, .badResponse)
      }
    }
  }

  func testResultParsingPreservesMeaningfulWhitespace() throws {
    let value = "\n  第一段正文。\n\n第二段正文。\n"
    let data = try JSONSerialization.data(withJSONObject: ["result": value])
    XCTAssertEqual(try AIPolishRules.parseResult(from: data), value)
  }

  func testFullTextCommitRejectsChangedPrefixWithSameSuffix() {
    let original = "明天下午两点开会。请大家准时参加。"
    let changed = "会议已经取消。请大家准时参加。"
    XCTAssertTrue(AIPolishRules.canReplaceFullText(
      original: original,
      visibleBefore: "请大家准时参加。"))
    XCTAssertFalse(AIPolishRules.canCommitFullTextReplacement(
      original: original,
      recaptured: changed,
      currentSelection: nil,
      visibleBefore: "请大家准时参加。",
      expectedAfter: "",
      currentAfter: "",
      sameDocument: true))
  }

  func testFullTextCommitRejectsNewSelection() {
    let text = "明天下午两点开会。请大家准时参加。"
    XCTAssertFalse(AIPolishRules.canCommitFullTextReplacement(
      original: text,
      recaptured: text,
      currentSelection: "用户重新选中的正文",
      visibleBefore: "请大家准时参加。",
      expectedAfter: "",
      currentAfter: "",
      sameDocument: true))
  }

  func testFullTextCommitRejectsChangedDocument() {
    let text = "明天下午两点开会。请大家准时参加。"
    XCTAssertFalse(AIPolishRules.canCommitFullTextReplacement(
      original: text,
      recaptured: text,
      currentSelection: nil,
      visibleBefore: "请大家准时参加。",
      expectedAfter: "",
      currentAfter: "",
      sameDocument: false))
  }

  func testFullTextCommitRejectsChangedAfterContext() {
    let text = "明天下午两点开会。请大家准时参加。"
    XCTAssertFalse(AIPolishRules.canCommitFullTextReplacement(
      original: text,
      recaptured: text,
      currentSelection: nil,
      visibleBefore: "请大家准时参加。",
      expectedAfter: "",
      currentAfter: "新增内容",
      sameDocument: true))
  }

  func testFullTextCommitAllowsUnchangedRecapture() {
    let text = "明天下午两点开会。请大家准时参加。"
    XCTAssertTrue(AIPolishRules.canCommitFullTextReplacement(
      original: text,
      recaptured: text,
      currentSelection: nil,
      visibleBefore: "请大家准时参加。",
      expectedAfter: "",
      currentAfter: "",
      sameDocument: true))
  }

  func testCappedLinesSingleOversizedLineRespectsCharacterLimit() {
    let line = String(repeating: "长", count: 200)
    let result = AIPolishDebugLog.cappedLines(
      [line],
      maxLines: 10,
      maxCharacters: 40)
    XCTAssertEqual(result.count, 1)
    guard let first = result.first else { return }
    XCTAssertLessThanOrEqual(first.count, 40)
    XCTAssertTrue(first.contains("truncated"))
  }

  func testCappedLinesVerySmallLimitIsSafe() {
    let result = AIPolishDebugLog.cappedLines(
      ["这是一段超长日志"],
      maxLines: 1,
      maxCharacters: 3)
    XCTAssertEqual(result.count, 1)
    guard let first = result.first else { return }
    XCTAssertLessThanOrEqual(first.count, 3)
  }

  func testCappedLinesZeroLimitsReturnEmpty() {
    XCTAssertTrue(AIPolishDebugLog.cappedLines(
      ["header"],
      maxLines: 0,
      maxCharacters: 10).isEmpty)
    XCTAssertTrue(AIPolishDebugLog.cappedLines(
      ["header"],
      maxLines: 10,
      maxCharacters: 0).isEmpty)
  }
}
