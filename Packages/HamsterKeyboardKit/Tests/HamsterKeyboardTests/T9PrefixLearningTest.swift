//
//  T9PrefixLearningTest.swift
//  HamsterKeyboardKitTests
//

import XCTest
@testable import HamsterKeyboardKit

final class T9PrefixLearningTest: XCTestCase {
  func testRecordQueryAndThreshold() {
    let store = T9PrefixLearningStore(storeURL: nil)

    store.record(keys: "6364286364", word: "能不能")
    XCTAssertTrue(store.suggestions(forPrefix: "6364286", limit: 3).isEmpty)

    store.record(keys: "6364286364", word: "能不能")
    let result = store.suggestions(forPrefix: "6364286", limit: 3)
    XCTAssertEqual(result.map { $0.word }, ["能不能"])
    XCTAssertEqual(result.first?.keys, "6364286364")
  }

  func testPrefixMustBeStrictlyLonger() {
    let store = T9PrefixLearningStore(storeURL: nil)

    for _ in 0..<2 {
      store.record(keys: "6364", word: "你好")
      store.record(keys: "63642", word: "不能")
    }

    let result = store.suggestions(forPrefix: "6364", limit: 10)
    XCTAssertEqual(result.map { $0.keys }, ["63642"])
    XCTAssertFalse(result.contains { $0.keys == "6364" })
  }

  func testSortingCountThenWordLengthThenLexicographic() {
    let store = T9PrefixLearningStore(storeURL: nil)

    for _ in 0..<3 { store.record(keys: "7777", word: "高频") }
    for _ in 0..<2 { store.record(keys: "7778", word: "低频") }

    let byCount = store.suggestions(forPrefix: "777", limit: 10)
    XCTAssertEqual(byCount.map { $0.word }, ["高频", "低频"])

    let store2 = T9PrefixLearningStore(storeURL: nil)
    for _ in 0..<2 {
      store2.record(keys: "8888", word: "能不能")
      store2.record(keys: "8889", word: "不能")
      store2.record(keys: "8882", word: "北京")
      store2.record(keys: "8883", word: "上海")
    }

    let sorted = store2.suggestions(forPrefix: "888", limit: 10)
    XCTAssertEqual(sorted.map { $0.word }, ["不能", "上海", "北京", "能不能"])
  }

  func testValidationRejectsInvalidKeysAndWords() {
    let store = T9PrefixLearningStore(storeURL: nil)

    for _ in 0..<2 {
      store.record(keys: "1234", word: "你好")
      store.record(keys: "6360", word: "你好")
      store.record(keys: "636", word: "你好")
      store.record(keys: "636a", word: "你好")
      store.record(keys: "6364", word: "你")
      store.record(keys: "6365", word: "你好a")
      store.record(keys: "6366", word: String(repeating: "你", count: 13))
    }

    XCTAssertTrue(store.entries.isEmpty)
    XCTAssertTrue(store.suggestions(forPrefix: "", limit: 100).isEmpty)
  }

  func testPerKeyWordLimitEvictsLowest() {
    let store = T9PrefixLearningStore(storeURL: nil, maxKeys: 10, maxWordsPerKeys: 2)

    for _ in 0..<3 { store.record(keys: "2222", word: "高频") }
    for _ in 0..<2 { store.record(keys: "2222", word: "中频") }
    for _ in 0..<1 { store.record(keys: "2222", word: "低频") }

    XCTAssertEqual(store.entries["2222"]?.count, 2)
    XCTAssertNil(store.entries["2222"]?["低频"])

    let result = store.suggestions(forPrefix: "222", limit: 10)
    XCTAssertEqual(result.map { $0.word }, ["高频", "中频"])
  }

  func testMaxKeysEvictsLowestTotal() {
    let store = T9PrefixLearningStore(storeURL: nil, maxKeys: 2, maxWordsPerKeys: 8)

    for _ in 0..<5 { store.record(keys: "3333", word: "高频") }
    for _ in 0..<4 { store.record(keys: "4444", word: "中频") }
    for _ in 0..<1 { store.record(keys: "5555", word: "低频") }

    XCTAssertEqual(store.entries.count, 2)
    XCTAssertNotNil(store.entries["3333"])
    XCTAssertNotNil(store.entries["4444"])
    XCTAssertNil(store.entries["5555"])
  }

  /// 3.2.65: Rime 选中的候选排第一，前缀预测词紧随其后。
  /// 场景：打 6364（neng），选中「能」，预测「能不能」「孟村」不得抢到它前面。
  @MainActor
  func testHighlightedCandidateFirstThenPrefixSuggestions() {
    let store = T9PrefixLearningStore(storeURL: nil)
    for _ in 0..<3 { store.record(keys: "6364286364", word: "能不能") }
    for _ in 0..<2 { store.record(keys: "6364286", word: "孟村") }

    let context = RimeContext()
    context.t9SchemaActive = true
    context.t9PrefixLearningStoreStorage = store

    let candidates = [
      CandidateSuggestion(index: 0, label: "1", text: "能", isAutocomplete: true),
      CandidateSuggestion(index: 1, label: "2", text: "梦"),
      CandidateSuggestion(index: 2, label: "3", text: "猛"),
      CandidateSuggestion(index: 3, label: "4", text: "蒙"),
    ]
    let result = context.applyPrefixCandidates(to: candidates, currentKeys: "6364")

    XCTAssertEqual(result.map { $0.text }, ["能", "能不能", "孟村", "梦", "猛", "蒙"])
    XCTAssertTrue(result[0].isAutocomplete)
    XCTAssertEqual(result[0].index, 0)
    // 前缀候选的负数索引编码不变，点选仍对得上 prefixCandidates。
    XCTAssertEqual(result[1].index, -1)
    XCTAssertEqual(result[2].index, -2)
    XCTAssertEqual(context.prefixCandidates, ["能不能", "孟村"])
  }

  /// 3.2.65: 选中的候选本身就是预测词时，去重后它仍排第一且保留选中标记。
  @MainActor
  func testHighlightedPrefixWordStaysFirst() {
    let store = T9PrefixLearningStore(storeURL: nil)
    for _ in 0..<3 { store.record(keys: "6364286", word: "孟村") }
    for _ in 0..<2 { store.record(keys: "6364286364", word: "能不能") }

    let context = RimeContext()
    context.t9SchemaActive = true
    context.t9PrefixLearningStoreStorage = store

    let candidates = [
      CandidateSuggestion(index: 0, label: "1", text: "能不能", isAutocomplete: true),
      CandidateSuggestion(index: 1, label: "2", text: "能"),
    ]
    let result = context.applyPrefixCandidates(to: candidates, currentKeys: "6364")

    XCTAssertEqual(result.map { $0.text }, ["能不能", "孟村", "能"])
    XCTAssertTrue(result[0].isAutocomplete)
    XCTAssertEqual(result[0].index, -2)
  }

  func testPersistenceRoundtrip() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let url = dir.appendingPathComponent("t9_prefix_learned.json")
    let store = T9PrefixLearningStore(storeURL: url)

    store.record(keys: "6364286364", word: "能不能")
    store.record(keys: "6364286364", word: "能不能")

    let reloaded = T9PrefixLearningStore(storeURL: url)
    let result = reloaded.suggestions(forPrefix: "6364286", limit: 3)
    XCTAssertEqual(result.map { $0.word }, ["能不能"])
    XCTAssertEqual(result.first?.keys, "6364286364")
  }
}
