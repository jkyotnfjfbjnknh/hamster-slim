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
import HamsterKit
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

  func testStoreApplyReplacesPartialWordWithSpace() {
    let store = EnglishSuggestionStore(index: makeIndex())
    let proxy = FakeTextDocumentProxy()
    proxy.text = "say hel"
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    let candidate = store.candidates.first { $0.text == "hello" }
    XCTAssertNotNil(candidate)
    store.apply(candidate!, to: proxy)
    // 3.2.33: 部分词被整词替换，并在词后自动补一个空格
    XCTAssertEqual(proxy.text, "say hello ")
    XCTAssertEqual(store.currentWord, "")
    XCTAssertTrue(store.candidates.isEmpty)
    // 空格后刷新：当前词已结束，候选保持清空
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
    // 上屏后对同一个词不再弹联想（抑制），词被改动后恢复
    store.update(contextBeforeInput: "say hell", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["hello"])
  }

  func testStoreApplySpaceCanBeDeletedBackToWordEnd() {
    let store = EnglishSuggestionStore(index: makeIndex())
    let proxy = FakeTextDocumentProxy()
    proxy.text = "say hel"
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    let candidate = store.candidates.first { $0.text == "hello" }
    XCTAssertNotNil(candidate)
    store.apply(candidate!, to: proxy)
    XCTAssertEqual(proxy.text, "say hello ")

    // 退格删掉自动补的空格，回到所选词词尾；候选仍被抑制，不立刻重弹。
    proxy.deleteBackward()
    XCTAssertEqual(proxy.text, "say hello")
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
  }

  func testStoreConsecutiveSelectionsDoNotDoubleSpace() {
    let store = EnglishSuggestionStore(index: makeIndex())
    let proxy = FakeTextDocumentProxy()
    proxy.text = "hel"
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    let first = store.candidates.first { $0.text == "hello" }
    XCTAssertNotNil(first)
    store.apply(first!, to: proxy)
    XCTAssertEqual(proxy.text, "hello ")

    // 紧接着输入下一个词并选词：两次选词之间只有单个空格，不叠双空格。
    proxy.insertText("wor")
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    let second = store.candidates.first { $0.text == "world" }
    XCTAssertNotNil(second)
    store.apply(second!, to: proxy)
    XCTAssertEqual(proxy.text, "hello world ")
    XCTAssertFalse(proxy.text.contains("  "))
    XCTAssertTrue(store.candidates.isEmpty)
  }

  func testStoreRaisesCandidateCountBeyondThree() {
    let words = [
      "cab", "cafe", "cage", "cake", "call",
      "calm", "came", "camp", "can", "cap",
    ]
    let index = EnglishCompletionIndex(words: words)
    // 索引默认上限已放开，不再只回 3 个。
    XCTAssertEqual(index.completions(forTypedWord: "ca").count, 10)
    let store = EnglishSuggestionStore(index: index)
    store.update(contextBeforeInput: "ca", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.count, 10)
    XCTAssertEqual(
      store.candidates.map { $0.text },
      ["cab", "can", "cap", "cafe", "cage", "cake", "call", "calm", "came", "camp"])
  }

  func testStoreCapsRenderedCandidatesAtMax() {
    let letters: [Character] = Array("abcdefghijklmnopqrstuvwxyz")
    var words: [String] = []
    words.reserveCapacity(45)
    for offset in 0 ..< 45 {
      let first = String(letters[offset % 26])
      let second = String(letters[offset / 26])
      words.append("zz" + first + second)
    }
    let store = EnglishSuggestionStore(index: EnglishCompletionIndex(words: words))
    store.update(contextBeforeInput: "zz", contextAfterInput: nil as String?)
    // 有上限地放开：最多 30 个，不全量渲染 45 个。
    XCTAssertEqual(store.candidates.count, EnglishSuggestionStore.maxCandidates)
    XCTAssertEqual(EnglishSuggestionStore.maxCandidates, 30)
    XCTAssertLessThan(store.candidates.count, words.count)
  }

  func testStoreWithoutIndexStaysEmpty() {
    let store = EnglishSuggestionStore(index: nil)
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
  }

  // MARK: - 外挂词库包词表（build/english_words.txt）

  private func makeTempWordlistDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("EnglishSuggestionTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  private func writeWordlist(_ content: String, to url: URL, mtime: TimeInterval) throws {
    try content.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSince1970: mtime)],
      ofItemAtPath: url.path)
  }

  func testExternalWordlistFileLoadsFromPackBuildDirectory() throws {
    let dir = try makeTempWordlistDir()
    let url = dir.appendingPathComponent("english_words.txt")
    try writeWordlist("# header\nhello\nhelp\nworld\n", to: url, mtime: 1_000)

    let store = EnglishSuggestionStore(wordlistURLs: [url])
    store.warmUp()
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["help", "hello"])
  }

  func testExternalWordlistFileReloadsAfterPackUpdate() throws {
    let dir = try makeTempWordlistDir()
    let url = dir.appendingPathComponent("english_words.txt")
    try writeWordlist("hello\nhelp\n", to: url, mtime: 1_000)

    let store = EnglishSuggestionStore(wordlistURLs: [url])
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["help", "hello"])

    // 词库包更新替换词表（mtime 变化）后，下一次查询自动重载。
    try writeWordlist("helm\nhello\n", to: url, mtime: 2_000)
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["helm", "hello"])
  }

  func testMissingExternalWordlistGivesEmptyAndAppearsLater() throws {
    let dir = try makeTempWordlistDir()
    let url = dir.appendingPathComponent("english_words.txt")

    // 旧词库包没有 english_words.txt：联想为空、不崩。
    let store = EnglishSuggestionStore(wordlistURLs: [url])
    store.warmUp()
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)

    // 之后安装带词表的新词库包，无需重启 store 即可出联想。
    try writeWordlist("hello\nhelp\n", to: url, mtime: 1_000)
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["help", "hello"])
  }

  func testWordlistFileCandidateOrderPrefersFirstExistingFile() throws {
    let dir = try makeTempWordlistDir()
    let first = dir.appendingPathComponent("build/english_words.txt")
    let second = dir.appendingPathComponent("shared/english_words.txt")
    try FileManager.default.createDirectory(at: first.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
    try writeWordlist("help\n", to: first, mtime: 1_000)
    try writeWordlist("hello\n", to: second, mtime: 1_000)

    let store = EnglishSuggestionStore(wordlistURLs: [first, second])
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["help"])
  }

  // MARK: - 3.2.31 真机输入路径（字母直上屏不回调 textDidChange）

  func testDirectAlphabeticInsertRefreshesSuggestionsWithoutTextDidChange() throws {
    let groupDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("EnglishSuggestionInputPath-\(UUID().uuidString)", isDirectory: true)
    let buildDir = groupDir.appendingPathComponent("InputSchema/Rime/build", isDirectory: true)
    try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)
    try "help\nhello\n".write(
      to: buildDir.appendingPathComponent("english_words.txt"),
      atomically: true,
      encoding: .utf8)
    addTeardownBlock {
      AppGroupResolver.forceGroupURL = nil
      AppGroupResolver.forceUnavailable = false
      try? FileManager.default.removeItem(at: groupDir)
    }
    AppGroupResolver.forceUnavailable = false
    AppGroupResolver.forceGroupURL = groupDir

    let controller = FakeProxyKeyboardInputViewController()
    controller.keyboardContext.hamsterConfiguration = HamsterConfiguration(
      keyboard: KeyboardConfiguration(liquidGlassStyle: true, doubaoStyle: false))
    controller.keyboardContext.setKeyboardType(.alphabetic(.lowercased))

    // 真机字母键走 insertSymbol -> insertTextPatch 直接改 documentProxy，
    // 不经过 insertText 的 alphabetic 分支，也不会回调 textDidChange。
    for ch in "hel" {
      controller.insertSymbol(Symbol(char: String(ch)))
    }

    // 英文联想刷新被安排到下一轮主线程（等代理文本更新），这里等它跑完。
    let refreshed = expectation(description: "english suggestions refreshed after direct insert")
    DispatchQueue.main.async { refreshed.fulfill() }
    wait(for: [refreshed], timeout: 2)

    XCTAssertEqual(controller.keyboardContext.englishSuggestionStore.currentWord, "hel")
    XCTAssertEqual(
      controller.keyboardContext.englishSuggestionStore.candidates.map { $0.text },
      ["help", "hello"])
  }

  // MARK: - 砖版包内零字库

  func testBundledWordlistAbsentInBrick() {
    // 砖版包内零字库：无外挂词库时英文联想为空、不崩。
    // 显式传入空词表 URL，避免依赖环境（App Group/沙盒）是否恰好有残留词表。
    let store = EnglishSuggestionStore(wordlistURLs: [], nextWordURLs: [])
    store.warmUp()
    store.update(contextBeforeInput: "hell", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty,
                  "brick build has no bundled wordlist, got \(store.candidates.map { $0.text })")
  }
}

/// 测试用控制器：把文档代理换成内存假代理，走控制器真实的直上屏路径。
private final class FakeProxyKeyboardInputViewController: KeyboardInputViewController {
  let fakeProxy = FakeTextDocumentProxy()

  override var mainTextDocumentProxy: UITextDocumentProxy {
    fakeProxy
  }
}
