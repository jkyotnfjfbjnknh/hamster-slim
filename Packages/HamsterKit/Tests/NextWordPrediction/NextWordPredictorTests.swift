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

  // MARK: - 3.2.21 语料统计表（NextWordFileTable）

  private func makeFileTable(_ contents: String) throws -> (NextWordFileTable, URL) {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("nextword-test-\(UUID().uuidString).tsv")
    try contents.write(to: url, atomically: true, encoding: .utf8)
    let table = NextWordFileTable(candidateURLs: [url])
    table.reloadIfNeeded()
    return (table, url)
  }

  func testFileTableLoadsAndAnswers() throws {
    let (table, url) = try makeFileTable("我\t需要,了,必须\n知道\t的,我,我们\n")
    defer { try? FileManager.default.removeItem(at: url) }
    XCTAssertEqual(table.headCount, 2)
    XCTAssertEqual(table.nextWords(after: "我"), ["需要", "了", "必须"])
    XCTAssertTrue(table.contains("知道"))
    XCTAssertFalse(table.contains("他"))
  }

  func testFileTableBeatsSeedsButYieldsToLearning() throws {
    let (table, url) = try makeFileTable("我\t需要,了\n")
    defer { try? FileManager.default.removeItem(at: url) }
    let p = makePredictor()
    p.fileTable = table
    // 统计表排在种子表之前：第一位是统计表的「需要」，种子的「想」随后补齐
    let preds = p.predictions(after: "我")
    XCTAssertEqual(preds.first, "需要")
    XCTAssertTrue(preds.contains("想"))
    // 学习层最高：学过的搭配顶到统计表之前
    p.record(previous: "我", next: "开会")
    XCTAssertEqual(p.predictions(after: "我").first, "开会")
  }

  func testFileTableSuffixFallback() throws {
    let (table, url) = try makeFileTable("武器\t装备,弹药\n")
    defer { try? FileManager.default.removeItem(at: url) }
    let p = makePredictor()
    p.fileTable = table
    // 整词不在任何表里时，尾 2 字命中统计表
    XCTAssertEqual(p.predictions(after: "没有武器"), ["装备", "弹药"])
  }

  // MARK: - 3.2.22 弹出播种：光标前文取尾

  func testDocumentTailExtraction() {
    typealias P = NextWordPredictor
    XCTAssertNil(P.documentTailForPrediction(nil))
    XCTAssertNil(P.documentTailForPrediction(""))
    XCTAssertNil(P.documentTailForPrediction("hello"))
    XCTAssertNil(P.documentTailForPrediction("你好，")) // 尾随标点截断后为空
    XCTAssertEqual(P.documentTailForPrediction("你好"), "你好")
    XCTAssertEqual(P.documentTailForPrediction("我想想，今天去哪"), "今天去哪")
    XCTAssertEqual(P.documentTailForPrediction("abc我们"), "我们")
    XCTAssertEqual(P.documentTailForPrediction("价格是100元"), "元")
    // 超过 8 字只取尾 8 字
    XCTAssertEqual(P.documentTailForPrediction("一二三四五六七八九十"), "三四五六七八九十")
    // 取到的尾必可预测
    if let tail = P.documentTailForPrediction("就这么说定了，我们明天") {
      XCTAssertTrue(P.isPredictable(tail))
    } else {
      XCTFail("应取到尾部中文")
    }
  }

  func testMissingFileTableFallsBackToSeeds() {
    let p = makePredictor()
    p.fileTable = NextWordFileTable(candidateURLs: [
      FileManager.default.temporaryDirectory.appendingPathComponent("no-such-nextword.tsv")
    ])
    XCTAssertEqual(p.predictions(after: "我").first, "想")
  }

  // MARK: - 3.2.41 新表优先、旧表回退

  private func makeTableDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("nextword-pi-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  func testPiTablePreferredOverOldTable() throws {
    let dir = try makeTableDir()
    let pi = dir.appendingPathComponent("nextword_pi.tsv")
    let old = dir.appendingPathComponent("nextword.tsv")
    try "我\t想,要\n".write(to: pi, atomically: true, encoding: .utf8)
    try "我\t需要\n".write(to: old, atomically: true, encoding: .utf8)
    let table = NextWordFileTable(candidateURLs: [pi, old])
    table.reloadIfNeeded()
    XCTAssertEqual(table.nextWords(after: "我"), ["想", "要"])
    XCTAssertEqual(table.headCount, 1)
  }

  func testPiTableMissingFallsBackToOldTable() throws {
    let dir = try makeTableDir()
    let pi = dir.appendingPathComponent("nextword_pi.tsv")
    let old = dir.appendingPathComponent("nextword.tsv")
    try "我\t需要\n".write(to: old, atomically: true, encoding: .utf8)
    let table = NextWordFileTable(candidateURLs: [pi, old])
    table.reloadIfNeeded()
    XCTAssertEqual(table.nextWords(after: "我"), ["需要"])
  }

  func testUnreadablePiTableFallsBackToOldTable() throws {
    let dir = try makeTableDir()
    let pi = dir.appendingPathComponent("nextword_pi.tsv")
    let old = dir.appendingPathComponent("nextword.tsv")
    // 非法 UTF-8：文件存在但读不出可用文本，必须回退旧表。
    try Data([0xFF, 0xFE, 0x00, 0x81]).write(to: pi)
    try "我\t需要\n".write(to: old, atomically: true, encoding: .utf8)
    let table = NextWordFileTable(candidateURLs: [pi, old])
    table.reloadIfNeeded()
    XCTAssertEqual(table.nextWords(after: "我"), ["需要"])
  }

  func testEmptyPiTableFallsBackToOldTable() throws {
    let dir = try makeTableDir()
    let pi = dir.appendingPathComponent("nextword_pi.tsv")
    let old = dir.appendingPathComponent("nextword.tsv")
    try "".write(to: pi, atomically: true, encoding: .utf8)
    try "我\t需要\n".write(to: old, atomically: true, encoding: .utf8)
    let table = NextWordFileTable(candidateURLs: [pi, old])
    table.reloadIfNeeded()
    XCTAssertEqual(table.nextWords(after: "我"), ["需要"])
  }

  func testPiTableAppearingLaterIsPickedUpOnReload() throws {
    let dir = try makeTableDir()
    let pi = dir.appendingPathComponent("nextword_pi.tsv")
    let old = dir.appendingPathComponent("nextword.tsv")
    try "我\t需要\n".write(to: old, atomically: true, encoding: .utf8)
    let table = NextWordFileTable(candidateURLs: [pi, old])
    table.reloadIfNeeded()
    XCTAssertEqual(table.nextWords(after: "我"), ["需要"])
    try "我\t想,要\n".write(to: pi, atomically: true, encoding: .utf8)
    table.reloadIfNeeded()
    XCTAssertEqual(table.nextWords(after: "我"), ["想", "要"])
  }
}
