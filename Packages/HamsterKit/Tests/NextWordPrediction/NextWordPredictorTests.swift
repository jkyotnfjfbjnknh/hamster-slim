//
//  NextWordPredictorTests.swift
//  3.2.19 九键下文预测核心逻辑单测（CI 必跑）。
//

import XCTest
@testable import HamsterKit

final class NextWordPredictorTests: XCTestCase {
  private func makePredictor() -> NextWordPredictor {
    NextWordPredictor(storeURL: nil)
  }

  func testSeedHitsForCommonHeads() {
    let p = makePredictor()
    XCTAssertEqual(p.predictions(after: "我").first, "想")
    XCTAssertTrue(p.predictions(after: "你").contains("好"))
    XCTAssertTrue(p.predictions(after: "在").contains("哪"))
    XCTAssertTrue(p.predictions(after: "今天").contains("晚上"))
    XCTAssertTrue(p.predictions(after: "谢谢").contains("你"))
  }

  func testUnknownHeadReturnsEmpty() {
    let p = makePredictor()
    XCTAssertTrue(p.predictions(after: "龘龘").isEmpty)
  }

  func testNonChineseNeverPredicts() {
    let p = makePredictor()
    XCTAssertTrue(p.predictions(after: "hello").isEmpty)
    XCTAssertTrue(p.predictions(after: "好a").isEmpty)
    XCTAssertTrue(p.predictions(after: "你好，").isEmpty)
    XCTAssertTrue(p.predictions(after: "").isEmpty)
  }

  func testLimitAndDedup() {
    let p = makePredictor()
    let preds = p.predictions(after: "我", limit: 5)
    XCTAssertEqual(preds.count, 5)
    XCTAssertEqual(Set(preds).count, preds.count)
  }

  func testSuffixFallbackForSentenceCommit() {
    let p = makePredictor()
    // 整句上屏：以尾词「吃饭」为词头接续
    let preds = p.predictions(after: "我们去吃饭")
    XCTAssertFalse(preds.isEmpty)
    XCTAssertEqual(preds, p.predictions(after: "吃饭"))
  }

  func testLearningBoostsRecordedPairToFront() {
    let p = makePredictor()
    // 种子序里「我」的第一位是「想」；反复学「我 -> 开会」后应顶到第一
    for _ in 0 ..< 3 { p.record(previous: "我", next: "开会") }
    XCTAssertEqual(p.predictions(after: "我").first, "开会")
  }

  func testLearningCreatesNewHead() {
    let p = makePredictor()
    p.record(previous: "开会", next: "讨论")
    // 「开会」本身是种子词头，学到的搭配应排在种子之前
    XCTAssertEqual(p.predictions(after: "开会").first, "讨论")
  }

  func testRecordIgnoresNonChineseAndSelfPairs() {
    let p = makePredictor()
    p.record(previous: "我", next: "我")
    p.record(previous: "abc", next: "你好")
    XCTAssertNotEqual(p.predictions(after: "我").first, "我")
    XCTAssertTrue(p.predictions(after: "abc").isEmpty)
  }

  func testPersistenceRoundTrip() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("nextword-test-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let p1 = NextWordPredictor(storeURL: url)
    p1.record(previous: "我", next: "开会")
    let p2 = NextWordPredictor(storeURL: url)
    XCTAssertEqual(p2.predictions(after: "我").first, "开会")
  }
}
