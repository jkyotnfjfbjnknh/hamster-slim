//
//  EnglishNextWordTest.swift
//
//  3.2.35: 英文（字母）布局下一个词预测的单元测试。
//  覆盖：触发上下文（空格后/句首/标点后）、二元组索引解析与排序、
//  大小写跟随、点选上屏加空格与链式预测、继续打字/退格切回补全、
//  旧词库包缺 english_bigrams.tsv 不崩且补全不受影响、文件重载。
//

import Foundation
import HamsterKit
import UIKit
import XCTest

@testable import HamsterKeyboardKit

final class EnglishNextWordTest: XCTestCase {
  private let sampleBigrams = EnglishNextWordIndex(table: [
    "<s>": ["the", "i", "you"],
    "hello": ["world", "there"],
    "world": ["peace", "and"],
    "wor": ["world", "work"],
  ])

  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("EnglishNextWordTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  private func writeFile(_ content: String, to url: URL, mtime: TimeInterval) throws {
    try content.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSince1970: mtime)],
      ofItemAtPath: url.path)
  }

  private func waitForMainQueue() {
    let expectation = self.expectation(description: "main queue refresh")
    DispatchQueue.main.async { expectation.fulfill() }
    wait(for: [expectation], timeout: 2)
  }

  // MARK: - 触发上下文

  func testTriggerAfterWordSpace() throws {
    let afterHello = try XCTUnwrap(
      EnglishNextWordIndex.trigger(inContextBeforeInput: "say hello "))
    XCTAssertEqual(afterHello.previousWord, "hello")
    XCTAssertFalse(afterHello.isSentenceStart)
    XCTAssertFalse(afterHello.isUppercase)

    let afterContraction = try XCTUnwrap(
      EnglishNextWordIndex.trigger(inContextBeforeInput: "say don't "))
    XCTAssertEqual(afterContraction.previousWord, "don't")

    let afterUpper = try XCTUnwrap(
      EnglishNextWordIndex.trigger(inContextBeforeInput: "HELLO "))
    XCTAssertTrue(afterUpper.isUppercase)
  }

  func testTriggerSentenceStartAndPunctuation() throws {
    let sentenceStartContexts: [String?] = [nil, "", "   ", "Hello. ", "Hi! ", "Why? ", "line\n"]
    for context in sentenceStartContexts {
      let trigger = try XCTUnwrap(EnglishNextWordIndex.trigger(inContextBeforeInput: context))
      XCTAssertTrue(trigger.isSentenceStart, "expected sentence start for \(String(describing: context))")
      XCTAssertNil(trigger.previousWord)
    }
    // 逗号等非句末标点后不预测；正在打字、数字后、无尾随空白也不预测。
    XCTAssertNil(EnglishNextWordIndex.trigger(inContextBeforeInput: "hello,"))
    XCTAssertNil(EnglishNextWordIndex.trigger(inContextBeforeInput: "hello, "))
    XCTAssertNil(EnglishNextWordIndex.trigger(inContextBeforeInput: "hello"))
    XCTAssertNil(EnglishNextWordIndex.trigger(inContextBeforeInput: "123 "))
    XCTAssertNil(EnglishNextWordIndex.trigger(inContextBeforeInput: "hello wor"))
  }

  // MARK: - 二元组索引

  func testBigramIndexParsesAndPredicts() {
    let text = """
    # comment
    <s>\tthe,i
    hello\tworld,there
    WORLD\tpeace
    malformed line
    """
    let index = EnglishNextWordIndex(text: text)
    XCTAssertEqual(index.headCount, 3)
    XCTAssertEqual(index.predictions(after: nil), ["the", "i"])
    XCTAssertEqual(index.predictions(after: "Hello"), ["world", "there"])
    XCTAssertEqual(index.predictions(after: "WORLD"), ["peace"])
    XCTAssertEqual(index.predictions(after: "hello", limit: 1), ["world"])
    XCTAssertEqual(index.predictions(after: "hello", limit: 0), [])
    XCTAssertEqual(index.predictions(after: "missing"), [])
  }

  func testCaseAdjustment() {
    let sentence = EnglishNextWordTrigger(previousWord: nil, isSentenceStart: true, isUppercase: false)
    XCTAssertEqual(EnglishNextWordIndex.caseAdjusted("the", trigger: sentence), "The")
    XCTAssertEqual(EnglishNextWordIndex.caseAdjusted("i", trigger: sentence), "I")
    XCTAssertEqual(EnglishNextWordIndex.caseAdjusted("i'm", trigger: sentence), "I'm")

    let afterHello = EnglishNextWordIndex.trigger(afterWord: "hello")
    XCTAssertEqual(EnglishNextWordIndex.caseAdjusted("world", trigger: afterHello), "world")
    XCTAssertEqual(EnglishNextWordIndex.caseAdjusted("i", trigger: afterHello), "I")
    XCTAssertEqual(EnglishNextWordIndex.caseAdjusted("i've", trigger: afterHello), "I've")

    let afterUpper = EnglishNextWordIndex.trigger(afterWord: "HELLO")
    XCTAssertEqual(EnglishNextWordIndex.caseAdjusted("world", trigger: afterUpper), "WORLD")

    let afterSingleI = EnglishNextWordIndex.trigger(afterWord: "I")
    XCTAssertFalse(afterSingleI.isUppercase)
  }

  // MARK: - Store：预测出现 / 点选 / 链式

  func testStoreShowsPredictionsAfterSpace() {
    let store = EnglishSuggestionStore(index: nil, nextWordIndex: sampleBigrams)
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertEqual(store.currentWord, "")
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world", "there"])
  }

  func testStoreSelectingCompletionChainsPrediction() throws {
    let completion = EnglishCompletionIndex(words: ["hello", "help"])
    let store = EnglishSuggestionStore(index: completion, nextWordIndex: sampleBigrams)
    let proxy = FakeTextDocumentProxy()
    proxy.text = "say hel"
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["help", "hello"])

    let hello = try XCTUnwrap(store.candidates.first { $0.text == "hello" })
    store.apply(hello, to: proxy)
    XCTAssertEqual(proxy.text, "say hello ")
    XCTAssertEqual(store.currentWord, "")
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world", "there"])
  }

  func testStoreSelectingPredictionAddsSpaceAndChains() throws {
    let store = EnglishSuggestionStore(index: nil, nextWordIndex: sampleBigrams)
    let proxy = FakeTextDocumentProxy()
    proxy.text = "hello "
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    let world = try XCTUnwrap(store.candidates.first { $0.text == "world" })
    store.apply(world, to: proxy)
    XCTAssertEqual(proxy.text, "hello world ")
    XCTAssertEqual(store.currentWord, "")
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["peace", "and"])

    let peace = try XCTUnwrap(store.candidates.first { $0.text == "peace" })
    store.apply(peace, to: proxy)
    XCTAssertEqual(proxy.text, "hello world peace ")
    XCTAssertFalse(proxy.text.contains("  "))
    XCTAssertFalse(store.isPredictingNextWord)
    XCTAssertTrue(store.candidates.isEmpty)
  }

  func testPredictionLimitCapsAtMax() {
    var nextWords: [String] = []
    for offset in 0 ..< 12 {
      nextWords.append("w\(offset)")
    }
    let bigrams = EnglishNextWordIndex(table: ["hello": nextWords])
    let store = EnglishSuggestionStore(index: nil, nextWordIndex: bigrams)
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.count, EnglishSuggestionStore.maxPredictionCandidates)
    XCTAssertEqual(EnglishSuggestionStore.maxPredictionCandidates, 8)
  }

  // MARK: - 切换回补全 / 标点

  func testTypingLetterSwitchesPredictionToCompletion() {
    let completion = EnglishCompletionIndex(words: ["hello", "help", "work", "world"])
    let store = EnglishSuggestionStore(index: completion, nextWordIndex: sampleBigrams)
    // 3.2.39: 输入框里已有的 "hello " 是播种上下文，不是本次上屏；真实键盘在弹出/
    // 光标移动时会先 primeLearningContext 记下基线。不播种的话首行 update 会把
    // 旧词 hello 记进学习表，随后 "hel" 的补全就按学习频次把 hello 排到 help 前面
    // （这是学习功能的预期行为，不是未学词排序变了）。
    store.primeLearningContext("hello ")
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world", "there"])

    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertFalse(store.isPredictingNextWord)
    XCTAssertEqual(store.currentWord, "hel")
    XCTAssertEqual(store.candidates.map { $0.text }, ["help", "hello"])

    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertTrue(store.isPredictingNextWord)
    store.update(contextBeforeInput: "wor", contextAfterInput: nil)
    XCTAssertFalse(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["work", "world"])
  }

  func testBackspaceFromSpaceSwitchesBackToCompletion() {
    let completion = EnglishCompletionIndex(words: ["work", "world"])
    let store = EnglishSuggestionStore(index: completion, nextWordIndex: sampleBigrams)
    store.update(contextBeforeInput: "wor ", contextAfterInput: nil)
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world", "work"])

    // 退格删掉空格，回到词中 -> 补全联想。
    store.update(contextBeforeInput: "wor", contextAfterInput: nil)
    XCTAssertFalse(store.isPredictingNextWord)
    XCTAssertEqual(store.currentWord, "wor")
    XCTAssertEqual(store.candidates.map { $0.text }, ["work", "world"])

    // 再退格删到空 -> 全部清空。
    store.update(contextBeforeInput: "", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)
  }

  func testPunctuationClearsAndSentenceStartCapitalizes() {
    let store = EnglishSuggestionStore(index: nil, nextWordIndex: sampleBigrams)
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertFalse(store.candidates.isEmpty)

    store.update(contextBeforeInput: "hello, ", contextAfterInput: nil)
    XCTAssertFalse(store.isPredictingNextWord)
    XCTAssertTrue(store.candidates.isEmpty)

    store.update(contextBeforeInput: "hello.", contextAfterInput: nil)
    XCTAssertTrue(store.candidates.isEmpty)

    store.update(contextBeforeInput: "hello. ", contextAfterInput: nil)
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["The", "I", "You"])

    store.update(contextBeforeInput: "hello! ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["The", "I", "You"])
  }

  // MARK: - 外挂二元组文件 / 旧包缺数据

  func testMissingBigramFileKeepsCompletionsAndRecoversLater() throws {
    let dir = try makeTempDir()
    let wordsURL = dir.appendingPathComponent("english_words.txt")
    let bigramURL = dir.appendingPathComponent("english_bigrams.tsv")
    try writeFile("help\nhello\n", to: wordsURL, mtime: 1_000)

    // 旧词库包没有 english_bigrams.tsv：预测为空、不崩，补全照常。
    let store = EnglishSuggestionStore(wordlistURLs: [wordsURL], nextWordURLs: [bigramURL])
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["help", "hello"])
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertFalse(store.isPredictingNextWord)
    XCTAssertTrue(store.candidates.isEmpty)

    // 安装带二元组表的新词库包后，无需重启 store 即可出预测。
    try writeFile("hello\tworld\n", to: bigramURL, mtime: 2_000)
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world"])
  }

  func testExternalBigramFileReloadsAfterPackUpdate() throws {
    let dir = try makeTempDir()
    let bigramURL = dir.appendingPathComponent("english_bigrams.tsv")
    try writeFile("hello\tworld\n", to: bigramURL, mtime: 1_000)

    let store = EnglishSuggestionStore(wordlistURLs: [], nextWordURLs: [bigramURL])
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world"])

    try writeFile("hello\tthere\n", to: bigramURL, mtime: 2_000)
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["there"])
  }

  func testBigramFileCandidateOrderPrefersFirstExistingFile() throws {
    let dir = try makeTempDir()
    let first = dir.appendingPathComponent("build/english_bigrams.tsv")
    let second = dir.appendingPathComponent("shared/english_bigrams.tsv")
    try FileManager.default.createDirectory(
      at: first.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
    try writeFile("hello\tfirst\n", to: first, mtime: 1_000)
    try writeFile("hello\tsecond\n", to: second, mtime: 1_000)

    let store = EnglishSuggestionStore(wordlistURLs: [], nextWordURLs: [first, second])
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["first"])
  }

  // MARK: - 真机输入路径：空格后直接刷新预测

  func testDirectAlphabeticSpaceRefreshesPredictionsWithoutTextDidChange() throws {
    let groupDir = try makeTempDir()
    let buildDir = groupDir.appendingPathComponent("InputSchema/Rime/build", isDirectory: true)
    try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)
    try writeFile("help\nhello\n", to: buildDir.appendingPathComponent("english_words.txt"), mtime: 1_000)
    try writeFile("hello\tworld\n", to: buildDir.appendingPathComponent("english_bigrams.tsv"), mtime: 1_000)
    addTeardownBlock {
      AppGroupResolver.forceGroupURL = nil
      AppGroupResolver.forceUnavailable = false
    }
    AppGroupResolver.forceUnavailable = false
    AppGroupResolver.forceGroupURL = groupDir

    let controller = NextWordFakeProxyKeyboardInputViewController()
    controller.keyboardContext.hamsterConfiguration = HamsterConfiguration(
      keyboard: KeyboardConfiguration(liquidGlassStyle: true, doubaoStyle: false))
    controller.keyboardContext.setKeyboardType(.alphabetic(.lowercased))

    for ch in "hel" {
      controller.insertSymbol(Symbol(char: String(ch)))
    }
    waitForMainQueue()
    XCTAssertEqual(controller.keyboardContext.englishSuggestionStore.currentWord, "hel")
    XCTAssertEqual(
      controller.keyboardContext.englishSuggestionStore.candidates.map { $0.text },
      ["help", "hello"])

    controller.insertSymbol(Symbol(char: " "))
    waitForMainQueue()
    XCTAssertEqual(controller.keyboardContext.englishSuggestionStore.currentWord, "")
    XCTAssertTrue(controller.keyboardContext.englishSuggestionStore.isPredictingNextWord)
    XCTAssertEqual(
      controller.keyboardContext.englishSuggestionStore.candidates.map { $0.text },
      ["world"])
  }
}

private final class NextWordFakeProxyKeyboardInputViewController: KeyboardInputViewController {
  let fakeProxy = FakeTextDocumentProxy()

  override var mainTextDocumentProxy: UITextDocumentProxy {
    fakeProxy
  }
}
