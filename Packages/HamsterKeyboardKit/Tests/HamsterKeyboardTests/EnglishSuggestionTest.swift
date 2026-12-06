//
//  EnglishSuggestionTest.swift
//
//  3.2.18: 英文（字母）布局前端联想的单元测试。
//  覆盖：前缀补全与排序（词长升序、同长字母序）、大小写跟随、
//  撇号词、已打完的词不再建议、无词境为空、光标前文的词提取、
//  store 的更新/清空/点选替换（假代理记录文本缓冲）。
//  索引逻辑用注入的小词表定版断言；另有一例验包内真实词表可加载。
//

import Foundation
import UIKit
import XCTest

@testable import HamsterKeyboardKit

/// 记录文本缓冲的假代理：光标恒在文末，insertText 追加、deleteBackward 删尾。
final class FakeTextDocumentProxy: NSObject, UITextDocumentProxy {
  var text = ""
  var documentContextBeforeInput: String? { text.isEmpty ? nil : text }
  var documentContextAfterInput: String? { nil }
  var hasText: Bool { !text.isEmpty }
  var selectedText: String?
  var documentInputMode: UITextInputMode?
  var documentIdentifier: UUID = .init()
  var autocapitalizationType: UITextAutocapitalizationType = .none
  var returnKeyType: UIReturnKeyType = .default

  func adjustTextPosition(byCharacterOffset offset: Int) {}
  func deleteBackward() { if !text.isEmpty { text.removeLast() } }
  func insertText(_ inserted: String) { text += inserted }
  func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
  func unmarkText() {}
}

final class EnglishSuggestionTest: XCTestCase {
  /// 定版小词表（顺序即词表序；排序规则是词长优先，故与此序基本无关）。
  private let sampleWords = [
    "the", "hello", "hell", "help", "world", "don't", "door", "done",
    "apple", "application", "apply", "iPhone", "word", "work",
  ]

  private func makeIndex() -> EnglishCompletionIndex {
    EnglishCompletionIndex(words: sampleWords)
  }

  // MARK: - 前缀补全与排序

  func testPrefixCompletionsRankedByLengthThenAlphabet() {
    let index = makeIndex()
    // hel -> hell(4) help(4) hello(5)，同长按字母序
    XCTAssertEqual(index.completions(forTypedWord: "hel"), ["hell", "help", "hello"])
    // don -> done(4) don't(5)（door 是 d-o-o，不以 don 开头）
    XCTAssertEqual(index.completions(forTypedWord: "don"), ["done", "don't"])
    // app -> apple(5) apply(5) application(11)
    XCTAssertEqual(index.completions(forTypedWord: "app"), ["apple", "apply", "application"])
  }

  func testExactWordIsNotSuggestedAgain() {
    let index = makeIndex()
    XCTAssertEqual(index.completions(forTypedWord: "hell"), ["hello"])
    XCTAssertEqual(index.completions(forTypedWord: "the"), [])
  }

  func testNoMatchAndEmptyPrefixGiveNoCompletions() {
    let index = makeIndex()
    XCTAssertEqual(index.completions(forTypedWord: "xyz"), [])
    XCTAssertEqual(index.completions(forTypedWord: ""), [])
    XCTAssertEqual(index.completions(forTypedWord: "hel", limit: 0), [])
  }

  func testLimitIsRespected() {
    let index = makeIndex()
    XCTAssertEqual(index.completions(forTypedWord: "wo", limit: 2), ["word", "work"])
  }

  // MARK: - 大小写跟随

  func testCasePatternFollowsTypedWord() {
    let index = makeIndex()
    XCTAssertEqual(index.completions(forTypedWord: "Hel"), ["Hell", "Help", "Hello"])
    XCTAssertEqual(index.completions(forTypedWord: "HEL"), ["HELL", "HELP", "HELLO"])
    XCTAssertEqual(index.completions(forTypedWord: "Don"), ["Done", "Don't"])
  }

  func testCanonicalCaseKeptForLowercaseInput() {
    let index = makeIndex()
    // 词表原形带大小写（专名）时，小写输入按原形展示
    XCTAssertEqual(index.completions(forTypedWord: "iph"), ["iPhone"])
    XCTAssertEqual(index.completions(forTypedWord: "IPH"), ["IPHONE"])
  }

  // MARK: - 撇号词

  func testApostropheWords() {
    let index = makeIndex()
    XCTAssertTrue(index.completions(forTypedWord: "don").contains("don't"))
    XCTAssertEqual(index.completions(forTypedWord: "don'"), ["don't"])
  }

  // MARK: - 词提取

  func testCurrentWordExtraction() {
    XCTAssertEqual(EnglishWordIndex.currentWord(inContextBeforeInput: "hello wor"), "wor")
    XCTAssertEqual(EnglishWordIndex.currentWord(inContextBeforeInput: "don't"), "don't")
    XCTAssertEqual(EnglishWordIndex.currentWord(inContextBeforeInput: "say don'"), "don'")
    XCTAssertEqual(EnglishWordIndex.currentWord(inContextBeforeInput: "'tis"), "tis")
    // 光标前是中文时，只取末尾的 ASCII 词（汉字不算英文词字符）
    XCTAssertEqual(EnglishWordIndex.currentWord(inContextBeforeInput: "你好wor"), "wor")
    XCTAssertNil(EnglishWordIndex.currentWord(inContextBeforeInput: "hello "))
    XCTAssertNil(EnglishWordIndex.currentWord(inContextBeforeInput: "abc123"))
    XCTAssertNil(EnglishWordIndex.currentWord(inContextBeforeInput: "你好"))
    XCTAssertNil(EnglishWordIndex.currentWord(inContextBeforeInput: ""))
    XCTAssertNil(EnglishWordIndex.currentWord(inContextBeforeInput: nil))
  }

  // MARK: - Store 更新 / 清空 / 替换

  func testStoreUpdateProducesCandidates() {
    let store = EnglishSuggestionStore(index: makeIndex())
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.currentWord, "hel")
    XCTAssertEqual(store.candidates.map { $0.text }, ["hell", "help", "hello"])
  }

  func testStoreClearsWhenNoWordInProgress() {
    let store = EnglishSuggestionStore(index: makeIndex())
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertFalse(store.candidates.isEmpty)
    // 空格后：无正在输入的词 -> 清空
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
    XCTAssertEqual(store.currentWord, "")
    // 退格删空同理
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    store.update(contextBeforeInput: "", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
  }

  func testStoreSuppressesWhenCursorIsMidWord() {
    let store = EnglishSuggestionStore(index: makeIndex())
    // 光标后紧跟字母（词中间）不出联想
    store.update(contextBeforeInput: "hel", contextAfterInput: "lo world")
    XCTAssertTrue(store.candidates.isEmpty)
  }

  func testStoreApplyReplacesPartialWordWithoutSpace() {
    let store = EnglishSuggestionStore(index: makeIndex())
    let proxy = FakeTextDocumentProxy()
    proxy.text = "say hel"
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    let candidate = store.candidates.first { $0.text == "hello" }
    XCTAssertNotNil(candidate)
    store.apply(candidate!, to: proxy)
    // 部分词被整词替换，不自动加空格
    XCTAssertEqual(proxy.text, "say hello")
    XCTAssertTrue(store.candidates.isEmpty)
    // 上屏后对同一个词不再弹联想（抑制），词被改动后恢复
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
    store.update(contextBeforeInput: "say hell", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["hello"])
  }

  func testStoreWithoutIndexStaysEmpty() {
    let store = EnglishSuggestionStore(index: nil)
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
  }

  // MARK: - 包内真实词表

  func testBundledWordlistLoads() {
    let store = EnglishSuggestionStore()
    store.warmUp()
    store.update(contextBeforeInput: "hell", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.map { $0.text }.contains("hello"),
                  "bundled wordlist should complete 'hell' with 'hello', got \(store.candidates.map { $0.text })")
    store.update(contextBeforeInput: "worl", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }.first, "world")
    store.update(contextBeforeInput: "don'", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }.first, "don't")
  }
}
