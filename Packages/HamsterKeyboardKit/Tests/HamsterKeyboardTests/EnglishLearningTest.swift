//
//  EnglishLearningTest.swift
//
//  3.2.39: 英文词频学习单元测试。
//  覆盖：词/词对记录与大小写归一、App Group 本地 JSON 落盘与重载、
//  补全候选学过的词按频次靠前、下一词预测学到的词对按次数排最前再补静态表、
//  点选补全/预测学习、直打完整词按空格上屏学习、重复刷新不重复计数、
//  前缀回退与 limit、句首预测保持静态、词/词对上限与淘汰、损坏文件不崩。
//

import Foundation
import HamsterKit
import UIKit
import XCTest

@testable import HamsterKeyboardKit

final class EnglishLearningTest: XCTestCase {
  private func makeTempLearningURL() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("EnglishLearningTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir.appendingPathComponent("english_learned.json")
  }

  // MARK: - 记录与持久化

  func testRecordWordAndPairNormalizesCaseAndPersists() throws {
    let url = try makeTempLearningURL()
    let store = EnglishLearningStore(storeURL: url)
    store.recordWord("Hello")
    store.recordWord("HELLO")
    store.recordPair(previous: "Say", next: "WORLD")

    XCTAssertEqual(store.wordCount(for: "hello"), 2)
    XCTAssertEqual(store.pairCount(previous: "say", next: "world"), 1)

    let reloaded = EnglishLearningStore(storeURL: url)
    XCTAssertEqual(reloaded.wordCount(for: "hello"), 2)
    XCTAssertEqual(reloaded.pairCount(previous: "say", next: "world"), 1)

    let text = try String(contentsOf: url, encoding: .utf8)
    XCTAssertTrue(text.contains("\"hello\""))
    XCTAssertTrue(text.contains("\"world\""))
    XCTAssertFalse(text.contains("Hello"), "learned words must be stored lowercased")
  }

  func testInvalidWordsAreIgnored() {
    let store = EnglishLearningStore(storeURL: nil)
    store.recordWord("")
    store.recordWord("123")
    store.recordWord("a-b")
    store.recordWord("   ")
    store.recordPair(previous: "hello", next: "123")
    store.recordPair(previous: "a-b", next: "world")

    XCTAssertTrue(store.allWordCounts.isEmpty)
    XCTAssertEqual(store.predictions(after: "hello", limit: 5), [])
    XCTAssertEqual(store.wordCount(for: "hello"), 0)
  }

  func testCorruptFileStartsEmptyAndCanWriteAgain() throws {
    let url = try makeTempLearningURL()
    try "not json".write(to: url, atomically: true, encoding: .utf8)

    let store = EnglishLearningStore(storeURL: url)
    XCTAssertEqual(store.wordCount(for: "hello"), 0)
    store.recordWord("hello")
    XCTAssertEqual(store.wordCount(for: "hello"), 1)

    let reloaded = EnglishLearningStore(storeURL: url)
    XCTAssertEqual(reloaded.wordCount(for: "hello"), 1)
  }

  // MARK: - 补全排序

  func testCompletionRankingPutsLearnedWordsFirstByCount() {
    let index = EnglishCompletionIndex(words: ["hell", "help", "hello"])
    XCTAssertEqual(index.completions(forTypedWord: "hel"), ["hell", "help", "hello"])
    XCTAssertEqual(
      index.completions(forTypedWord: "hel", learnedWordCounts: ["hello": 2]),
      ["hello", "hell", "help"])
    XCTAssertEqual(
      index.completions(forTypedWord: "hel", learnedWordCounts: ["hello": 2, "help": 1]),
      ["hello", "help", "hell"])
    XCTAssertEqual(
      index.completions(forTypedWord: "Hel", learnedWordCounts: ["hello": 1]),
      ["Hello", "Hell", "Help"])
  }

  func testStoreCompletionUsesLearnedWordCounts() {
    let learning = EnglishLearningStore(storeURL: nil)
    learning.recordWord("hello")
    let store = EnglishSuggestionStore(
      index: EnglishCompletionIndex(words: ["hell", "help", "hello"]),
      nextWordIndex: nil,
      learningStore: learning)
    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["hello", "hell", "help"])
  }

  // MARK: - 点选学习

  func testSelectingCompletionRecordsWordAndPairAndDoesNotDoubleCount() throws {
    let url = try makeTempLearningURL()
    let learning = EnglishLearningStore(storeURL: url)
    let next = EnglishNextWordIndex(table: ["say": ["hello"]])
    let store = EnglishSuggestionStore(
      index: EnglishCompletionIndex(words: ["hello", "help"]),
      nextWordIndex: next,
      learningStore: learning)
    let proxy = FakeTextDocumentProxy()
    proxy.text = "say hel"
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)

    let hello = try XCTUnwrap(store.candidates.first { $0.text == "hello" })
    store.apply(hello, to: proxy)
    XCTAssertEqual(proxy.text, "say hello ")
    XCTAssertEqual(learning.wordCount(for: "hello"), 1)
    XCTAssertEqual(learning.pairCount(previous: "say", next: "hello"), 1)

    // apply 之后的重复刷新（textDidChange/下一轮主线程刷新）不重复计数。
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    XCTAssertEqual(learning.wordCount(for: "hello"), 1)
    XCTAssertEqual(learning.pairCount(previous: "say", next: "hello"), 1)

    let reloaded = EnglishLearningStore(storeURL: url)
    XCTAssertEqual(reloaded.wordCount(for: "hello"), 1)
    XCTAssertEqual(reloaded.pairCount(previous: "say", next: "hello"), 1)
  }

  func testSelectingPredictionRecordsWordAndPairThenLearnedPairRanksFirst() throws {
    let learning = EnglishLearningStore(storeURL: nil)
    let next = EnglishNextWordIndex(table: [
      "hello": ["world", "there"],
      "world": ["peace", "and"],
    ])
    let store = EnglishSuggestionStore(
      index: EnglishCompletionIndex(words: ["hello", "world", "and", "peace"]),
      nextWordIndex: next,
      learningStore: learning)
    let proxy = FakeTextDocumentProxy()
    proxy.text = "hello "
    store.update(contextBeforeInput: proxy.documentContextBeforeInput, contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world", "there"])

    let world = try XCTUnwrap(store.candidates.first { $0.text == "world" })
    store.apply(world, to: proxy)
    XCTAssertEqual(proxy.text, "hello world ")
    XCTAssertEqual(learning.wordCount(for: "world"), 1)
    XCTAssertEqual(learning.pairCount(previous: "hello", next: "world"), 1)
    XCTAssertEqual(store.candidates.map { $0.text }, ["peace", "and"])

    let and = try XCTUnwrap(store.candidates.first { $0.text == "and" })
    store.apply(and, to: proxy)
    XCTAssertEqual(proxy.text, "hello world and ")
    XCTAssertEqual(learning.pairCount(previous: "world", next: "and"), 1)

    // 学到的 world -> and 排在静态表 peace 之前。
    store.update(contextBeforeInput: "world ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["and", "peace"])
  }

  // MARK: - 直打完整词按空格上屏

  func testDirectTypedWordWithSpaceLearnsWordAndPair() {
    let learning = EnglishLearningStore(storeURL: nil)
    let store = EnglishSuggestionStore(
      index: EnglishCompletionIndex(words: ["hello", "world"]),
      nextWordIndex: EnglishNextWordIndex(table: [:]),
      learningStore: learning)

    store.update(contextBeforeInput: "hel", contextAfterInput: nil)
    store.update(contextBeforeInput: "hello", contextAfterInput: nil)
    // 控制器在直打空格前调用：前文末尾是刚打完的完整词。
    store.learnCommittedWord(inContextBeforeInput: "hello")
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertEqual(learning.wordCount(for: "hello"), 1)

    // 同一上下文重复刷新不重复计数。
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertEqual(learning.wordCount(for: "hello"), 1)

    store.update(contextBeforeInput: "hello world", contextAfterInput: nil)
    store.learnCommittedWord(inContextBeforeInput: "hello world")
    store.update(contextBeforeInput: "hello world ", contextAfterInput: nil)
    XCTAssertEqual(learning.wordCount(for: "world"), 1)
    XCTAssertEqual(learning.pairCount(previous: "hello", next: "world"), 1)
  }

  func testTrailingSpaceUpdateAloneAlsoLearnsWithoutHook() {
    let learning = EnglishLearningStore(storeURL: nil)
    let store = EnglishSuggestionStore(
      index: EnglishCompletionIndex(words: ["say", "hello"]),
      nextWordIndex: EnglishNextWordIndex(table: [:]),
      learningStore: learning)

    store.update(contextBeforeInput: "say hello", contextAfterInput: nil)
    XCTAssertEqual(learning.wordCount(for: "hello"), 0)
    store.update(contextBeforeInput: "say hello ", contextAfterInput: nil)
    XCTAssertEqual(learning.wordCount(for: "hello"), 1)
    XCTAssertEqual(learning.pairCount(previous: "say", next: "hello"), 1)
    store.update(contextBeforeInput: "say hello ", contextAfterInput: nil)
    XCTAssertEqual(learning.wordCount(for: "hello"), 1)
  }

  // MARK: - 下一词预测排序 / 大小写 / 句首

  func testLearnedPredictionsAreCaseAdjustedAndSentenceStartStaysStatic() {
    let learning = EnglishLearningStore(storeURL: nil)
    learning.recordPair(previous: "HELLO", next: "World")
    let next = EnglishNextWordIndex(table: [
      "<s>": ["the"],
      "hello": ["there"],
    ])
    let store = EnglishSuggestionStore(index: nil, nextWordIndex: next, learningStore: learning)

    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world", "there"])

    store.update(contextBeforeInput: "HELLO ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["WORLD", "THERE"])

    store.update(contextBeforeInput: "Hello. ", contextAfterInput: nil)
    XCTAssertEqual(store.candidates.map { $0.text }, ["The"])
  }

  func testLearnedPredictionsWorkWhenStaticBigramIndexMissing() {
    let learning = EnglishLearningStore(storeURL: nil)
    learning.recordPair(previous: "hello", next: "world")
    let store = EnglishSuggestionStore(index: nil, nextWordIndex: nil, learningStore: learning)
    store.update(contextBeforeInput: "hello ", contextAfterInput: nil)
    XCTAssertTrue(store.isPredictingNextWord)
    XCTAssertEqual(store.candidates.map { $0.text }, ["world"])
  }

  func testLearnedPredictionPrefixFallbackAndLimit() {
    let learning = EnglishLearningStore(storeURL: nil)
    learning.recordPair(previous: "hello", next: "world")
    learning.recordPair(previous: "help", next: "me")
    XCTAssertEqual(learning.predictions(after: "hel", limit: 1).count, 1)
    let prefixed = Set(learning.predictions(after: "hel", limit: 5))
    XCTAssertTrue(prefixed.isSuperset(of: ["me", "world"]))
    XCTAssertEqual(learning.predictions(after: nil, limit: 5), [])
    XCTAssertEqual(learning.predictions(after: "unknown", limit: 5), [])
  }

  // MARK: - 上限与淘汰

  func testWordAndPairCapsEvictLowestCounts() {
    let learning = EnglishLearningStore(
      storeURL: nil,
      maxWords: 2,
      maxPairHeads: 2,
      maxNextPerHead: 2)

    learning.recordWord("alpha")
    learning.recordWord("beta")
    learning.recordWord("gamma")
    XCTAssertEqual(learning.allWordCounts.count, 2)
    XCTAssertEqual(learning.wordCount(for: "gamma"), 0)
    XCTAssertEqual(learning.wordCount(for: "alpha"), 1)
    XCTAssertEqual(learning.wordCount(for: "beta"), 1)

    learning.recordWord("beta")
    learning.recordWord("beta")
    learning.recordWord("delta")
    XCTAssertEqual(learning.wordCount(for: "beta"), 3)
    XCTAssertEqual(learning.wordCount(for: "delta"), 0)

    learning.recordPair(previous: "a", next: "one")
    learning.recordPair(previous: "a", next: "two")
    learning.recordPair(previous: "a", next: "two")
    learning.recordPair(previous: "a", next: "three")
    XCTAssertEqual(learning.pairCount(previous: "a", next: "two"), 2)
    XCTAssertEqual(learning.pairCount(previous: "a", next: "one"), 1)
    XCTAssertEqual(learning.pairCount(previous: "a", next: "three"), 0)

    learning.recordPair(previous: "b", next: "x")
    learning.recordPair(previous: "c", next: "y")
    XCTAssertEqual(learning.predictions(after: "c", limit: 5), [])
    XCTAssertEqual(learning.predictions(after: "b", limit: 5), ["x"])
    XCTAssertEqual(learning.predictions(after: "a", limit: 5), ["two", "one"])
  }
}
