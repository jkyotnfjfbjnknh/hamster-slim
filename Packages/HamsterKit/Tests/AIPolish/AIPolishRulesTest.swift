//
//  AIPolishRulesTest.swift
//  HamsterKitTests
//
//  AI 润色纯逻辑单测（3.2.43）：地址校验、可见字符计数与阈值、
//  启用判定、协议解析、基础错误映射。CI 运行；本机不整包 swift test。
//

import Foundation
import XCTest

@testable import HamsterKit

final class AIPolishRulesTest: XCTestCase {
  func testValidatedHTTPSURLTrimsAndAcceptsHTTPS() throws {
    let url = try AIPolishRules.validatedHTTPSURL("  https://example.com/polish \n")
    XCTAssertEqual(url.scheme?.lowercased(), "https")
    XCTAssertEqual(url.host, "example.com")
  }

  func testValidatedHTTPSURLRejectsNonHTTPSAndInvalidHost() {
    XCTAssertThrowsError(try AIPolishRules.validatedHTTPSURL("http://example.com/polish")) { error in
      XCTAssertEqual(error as? AIPolishError, .httpsRequired)
    }
    XCTAssertThrowsError(try AIPolishRules.validatedHTTPSURL("https://")) { error in
      XCTAssertEqual(error as? AIPolishError, .invalidAddress)
    }
    XCTAssertThrowsError(try AIPolishRules.validatedHTTPSURL("not a url")) { error in
      XCTAssertEqual(error as? AIPolishError, .invalidAddress)
    }
  }

  func testVisibleCharacterCountIgnoresWhitespaceAndNewlines() {
    XCTAssertEqual(AIPolishRules.visibleCharacterCount("  \n\t\r "), 0)
    XCTAssertEqual(AIPolishRules.visibleCharacterCount("你好世界"), 4)
    XCTAssertEqual(AIPolishRules.visibleCharacterCount("hello world"), 10)
    XCTAssertEqual(AIPolishRules.visibleCharacterCount("hello world!"), 11)
    XCTAssertEqual(AIPolishRules.visibleCharacterCount("中文 English 123"), 12)
  }

  func testHanCandidateIncludesBasicCompatibilityAndSupplementaryRanges() {
    for text in [
      "中", "繁體字", "2026-01-01 中文 AI", "\u{3400}", "\u{4DBF}",
      "\u{4E00}", "\u{9FFF}", "\u{F900}", "\u{FAFF}",
      "\u{20000}", "\u{2A6DF}", "\u{2A700}", "\u{2B740}",
      "\u{2B820}", "\u{2CEB0}", "\u{2EBF0}", "\u{2EE5F}",
      "\u{2F800}", "\u{2FA1F}", "\u{30000}", "\u{31350}", "\u{323AF}",
    ] {
      XCTAssertTrue(AIPolishRules.containsHanCharacter(text), text)
    }
    for text in ["", " \n\t", "hello world!", "12345678901", "。！？", "😀", "かな", "한글"] {
      XCTAssertFalse(AIPolishRules.containsHanCharacter(text), text)
    }
  }

  func testRequestTextValidationUsesCompleteTextAndStrictThreshold() {
    for text in ["", "   \n", "1234567890", "中123456789 \n"] {
      XCTAssertThrowsError(try AIPolishRules.validateRequestText(text)) { error in
        XCTAssertEqual(error as? AIPolishError, .notEnoughText)
      }
    }
    for text in ["hello world!", "12345678901", "😀😀😀😀😀😀😀😀😀😀😀"] {
      XCTAssertThrowsError(try AIPolishRules.validateRequestText(text)) { error in
        XCTAssertEqual(error as? AIPolishError, .chineseRequired)
      }
    }
    XCTAssertNoThrow(try AIPolishRules.validateRequestText("中1234567890"))
    XCTAssertNoThrow(try AIPolishRules.validateRequestText("中文前文。hello world!"))
    XCTAssertNoThrow(try AIPolishRules.validateRequestText("\u{20000}1234567890"))
    XCTAssertNoThrow(try AIPolishRules.validateRequestText(String(repeating: "中", count: 2000)))
    // 长度上限留给选区和全文各自的错误路径。
    XCTAssertNoThrow(try AIPolishRules.validateRequestText(String(repeating: "中", count: 2001)))
  }

  func testNewRequestErrorMessages() {
    XCTAssertEqual(AIPolishRules.message(for: AIPolishError.fullAccessRequired),
                   "请先为仓输入法开启完全访问")
    XCTAssertEqual(AIPolishRules.message(for: AIPolishError.chineseRequired),
                   "仅支持润色中文文本")
  }

  func testEnabledRequiresFullAccessURLTextThresholdAndIdle() {
    let url = URL(string: "https://example.com/polish")!
    XCTAssertTrue(AIPolishRules.isEnabled(
      hasFullAccess: true,
      workerURL: url,
      text: "hello world!",
      isBusy: false))
    XCTAssertFalse(AIPolishRules.isEnabled(
      hasFullAccess: false,
      workerURL: url,
      text: "hello world!",
      isBusy: false))
    XCTAssertFalse(AIPolishRules.isEnabled(
      hasFullAccess: true,
      workerURL: nil,
      text: "hello world!",
      isBusy: false))
    XCTAssertFalse(AIPolishRules.isEnabled(
      hasFullAccess: true,
      workerURL: url,
      text: "hello worl", // 10 个可见字符，不满足 > 10
      isBusy: false))
    XCTAssertFalse(AIPolishRules.isEnabled(
      hasFullAccess: true,
      workerURL: url,
      text: "hello world!",
      isBusy: true))
    XCTAssertFalse(AIPolishRules.isEnabled(
      hasFullAccess: true,
      workerURL: url,
      text: nil,
      isBusy: false))
  }

  func testRequestBodyAndResultParsing() throws {
    let body = try AIPolishRules.makeRequestBody(text: "你好\n世界")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(object["text"] as? String, "你好\n世界")

    let valid = try JSONSerialization.data(withJSONObject: ["result": "润色后的文字"])
    XCTAssertEqual(try AIPolishRules.parseResult(from: valid), "润色后的文字")

    let missing = try JSONSerialization.data(withJSONObject: ["text": "no result"])
    XCTAssertThrowsError(try AIPolishRules.parseResult(from: missing)) { error in
      XCTAssertEqual(error as? AIPolishError, .badResponse)
    }
    let empty = try JSONSerialization.data(withJSONObject: ["result": ""])
    XCTAssertThrowsError(try AIPolishRules.parseResult(from: empty)) { error in
      XCTAssertEqual(error as? AIPolishError, .badResponse)
    }
    let whitespaceOnly = try JSONSerialization.data(withJSONObject: ["result": "  \n "])
    XCTAssertThrowsError(try AIPolishRules.parseResult(from: whitespaceOnly)) { error in
      XCTAssertEqual(error as? AIPolishError, .badResponse)
    }
    XCTAssertThrowsError(try AIPolishRules.parseResult(from: Data("not json".utf8))) { error in
      XCTAssertEqual(error as? AIPolishError, .badResponse)
    }
  }

  func testResultRejectsInvisibleScalarsAndPreservesFormatting() throws {
    for result in [
      "\u{200B}", "\u{FEFF}", "\u{200D}\u{2060}", "\u{0000}\u{0007}",
      " \t\n\u{3000}\u{200B}\u{FEFF}\u{0000}",
    ] {
      let data = try JSONSerialization.data(withJSONObject: ["result": result])
      XCTAssertThrowsError(try AIPolishRules.parseResult(from: data)) { error in
        XCTAssertEqual(error as? AIPolishError, .badResponse)
      }
    }
    for result in ["  第一段。\n\n  第二段。\n", "\u{200B}正文\u{200D}", "👨‍👩‍👧‍👦"] {
      let data = try JSONSerialization.data(withJSONObject: ["result": result])
      XCTAssertEqual(try AIPolishRules.parseResult(from: data), result)
    }
  }

  func testSelectionStrategyLimitAndReplaceConsistency() {
    XCTAssertEqual(AIPolishRules.chooseSource(selectedText: "hello world!"), .selection)
    XCTAssertEqual(AIPolishRules.chooseSource(selectedText: nil), .fullText)
    XCTAssertEqual(AIPolishRules.chooseSource(selectedText: ""), .fullText)
    XCTAssertEqual(AIPolishRules.gateText(selectedText: "hi", fullText: "hello world!"), "hi")
    XCTAssertEqual(AIPolishRules.gateText(selectedText: nil, fullText: "hello world!"), "hello world!")
    XCTAssertEqual(AIPolishRules.gateText(selectedText: "", fullText: "hello world!"), "hello world!")

    XCTAssertTrue(AIPolishRules.isSelectionWithinLimit(String(repeating: "a", count: 2000)))
    XCTAssertFalse(AIPolishRules.isSelectionWithinLimit(String(repeating: "a", count: 2001)))
    XCTAssertTrue(AIPolishRules.canReplaceSelection(original: "原文", currentSelection: "原文"))
    XCTAssertFalse(AIPolishRules.canReplaceSelection(original: "原文", currentSelection: "改文"))
    XCTAssertFalse(AIPolishRules.canReplaceSelection(original: "原文", currentSelection: nil))
    XCTAssertFalse(AIPolishRules.canReplaceSelection(original: "原文", currentSelection: ""))
    XCTAssertEqual(AIPolishRules.textChangedMessage, "文本已变化，未替换")
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.selectionTooLong).contains("2000"))

    // 3.2.46: 全文替换校验可见后缀，宿主只给最后一句时不拿全等挡多句。
    XCTAssertTrue(AIPolishRules.canReplaceFullText(
      original: "前一句。最后一句。", visibleBefore: "前一句。最后一句。"))
    XCTAssertTrue(AIPolishRules.canReplaceFullText(
      original: "前一句。最后一句。", visibleBefore: "最后一句。"))
    XCTAssertFalse(AIPolishRules.canReplaceFullText(
      original: "前一句。最后一句。", visibleBefore: "前一句。"))
    XCTAssertFalse(AIPolishRules.canReplaceFullText(
      original: "前一句。最后一句。", visibleBefore: "最后一句。多字"))
    XCTAssertFalse(AIPolishRules.canReplaceFullText(
      original: "前一句。最后一句。", visibleBefore: ""))
    XCTAssertFalse(AIPolishRules.canReplaceFullText(
      original: "前一句。最后一句。", visibleBefore: nil))

    let url = URL(string: "https://example.com/polish")!
    XCTAssertTrue(AIPolishRules.isEnabled(
      hasFullAccess: true,
      workerURL: url,
      text: AIPolishRules.gateText(selectedText: "hello world!", fullText: "x"),
      isBusy: false))
    XCTAssertFalse(AIPolishRules.isEnabled(
      hasFullAccess: true,
      workerURL: url,
      text: AIPolishRules.gateText(selectedText: "hello worl!", fullText: "hello world! long full text"),
      isBusy: false))
  }

  func testFullTextCommitRequiresRecaptureDocumentSelectionAndBothContexts() {
    let original = "前一句。最后一句。"
    func canCommit(
      recaptured: String = "前一句。最后一句。",
      selection: String? = nil,
      before: String? = "最后一句。",
      after: String = "光标后文",
      sameDocument: Bool = true
    ) -> Bool {
      AIPolishRules.canCommitFullTextReplacement(
        original: original,
        recaptured: recaptured,
        currentSelection: selection,
        visibleBefore: before,
        expectedAfter: "光标后文",
        currentAfter: after,
        sameDocument: sameDocument)
    }

    XCTAssertTrue(canCommit())
    XCTAssertTrue(canCommit(selection: "", before: original))
    XCTAssertFalse(canCommit(sameDocument: false))
    XCTAssertFalse(canCommit(selection: "选区"))
    XCTAssertFalse(canCommit(selection: " "))
    XCTAssertFalse(canCommit(before: nil))
    XCTAssertFalse(canCommit(before: ""))
    XCTAssertFalse(canCommit(before: "另一句。"))
    XCTAssertFalse(canCommit(after: "后文已变"))
    XCTAssertFalse(canCommit(recaptured: ""))
    XCTAssertFalse(canCommit(recaptured: "最后一句。"))
    XCTAssertFalse(canCommit(recaptured: "前一句。最后一句。最后一句。"))
    // 可见后缀完全一致，仍不得删除已变化的前文。
    XCTAssertTrue(AIPolishRules.canReplaceFullText(original: original, visibleBefore: "最后一句。"))
    XCTAssertFalse(canCommit(recaptured: "新一句。最后一句。"))
    XCTAssertFalse(AIPolishRules.canCommitFullTextReplacement(
      original: "", recaptured: "", currentSelection: nil,
      visibleBefore: "", expectedAfter: "", currentAfter: "",
      sameDocument: true))
  }

  func testHTTPStatusAndBasicErrorMessageMapping() {
    XCTAssertNil(AIPolishRules.error(forHTTPStatus: 200))
    XCTAssertEqual(AIPolishRules.error(forHTTPStatus: 401), .unauthorized)
    XCTAssertEqual(AIPolishRules.error(forHTTPStatus: 403), .unauthorized)
    XCTAssertEqual(AIPolishRules.error(forHTTPStatus: 429), .rateLimited)
    XCTAssertEqual(AIPolishRules.error(forHTTPStatus: 503), .server(503))
    XCTAssertEqual(AIPolishRules.error(forHTTPStatus: 418), .badResponse)
    for status in [301, 302, 303, 307, 308] {
      XCTAssertEqual(AIPolishRules.error(forHTTPStatus: status), .badResponse)
    }

    for error: AIPolishError in [
      .notConfigured, .invalidAddress, .httpsRequired, .notEnoughText, .selectionTooLong, .busy,
      .fullAccessRequired, .chineseRequired,
      .timeout, .network, .rateLimited, .unauthorized, .server(500),
      .badResponse, .cancelled,
    ] {
      XCTAssertFalse(AIPolishRules.message(for: error).isEmpty)
    }
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.timeout).contains("超时"))
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.rateLimited).contains("频繁"))
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.rateLimited).contains("额度"))
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.unauthorized).contains("401"))
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.server(503)).contains("503"))
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.network).contains("网络"))
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.invalidAddress).contains("地址"))
    XCTAssertTrue(AIPolishRules.message(for: AIPolishError.badResponse).contains("格式"))
  }
  func testSelectionLikelyTruncatedDetectsHostHeadTailJoin() {
    // 真机 b57：全选 selectedText 只有首尾句，中间用双空格拼接。
    XCTAssertTrue(AIPolishRules.isSelectionLikelyTruncated("第一句。  最后一句。"))
    XCTAssertTrue(AIPolishRules.isSelectionLikelyTruncated("第一句！  最后一句？"))
    // 正常连续句（无双空格）不误判。
    XCTAssertFalse(AIPolishRules.isSelectionLikelyTruncated("第一句。第二句。第三句。"))
    // 逗号长文（无句末标点、无双空格）不误判。
    XCTAssertFalse(AIPolishRules.isSelectionLikelyTruncated("第一段，第二段，第三段，"))
    // 普通含双空格但无句末标点的文本不误判。
    XCTAssertFalse(AIPolishRules.isSelectionLikelyTruncated("hello  world"))
  }

}
