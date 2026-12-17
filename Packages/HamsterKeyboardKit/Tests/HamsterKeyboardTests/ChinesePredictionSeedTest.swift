//
//  ChinesePredictionSeedTest.swift
//
//  3.2.41: 九键中文下文预测「方案切好即补播种」单测。
//  覆盖：t9 方案就绪后 syncRimeSchemaWithKeyboardType 立即播种、
//  豆包风格门控、重复播种幂等、组字中/已有非预测候选时不覆盖、
//  新表 nextword_pi.tsv 优先、旧表 nextword.tsv 回退的候选路径顺序。
//

import Combine
import Foundation
import HamsterKit
import UIKit
import XCTest

@testable import HamsterKeyboardKit

final class ChinesePredictionSeedTest: XCTestCase {
  private func makeTempTable(_ contents: String) throws -> (NextWordFileTable, URL) {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("nextword-pi-seed-\(UUID().uuidString).tsv")
    try contents.write(to: url, atomically: true, encoding: .utf8)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    let table = NextWordFileTable(candidateURLs: [url])
    table.reloadIfNeeded()
    return (table, url)
  }

  private func makeController(doubaoStyle: Bool) -> ChinesePredictionFakeController {
    let controller = ChinesePredictionFakeController()
    controller.keyboardContext.hamsterConfiguration = HamsterConfiguration(
      keyboard: KeyboardConfiguration(liquidGlassStyle: true, doubaoStyle: doubaoStyle))
    controller.keyboardContext.setKeyboardType(.chineseNineGrid)
    return controller
  }

  // MARK: - 方案切好立即补播种

  @MainActor
  func testSyncRimeSchemaSeedsImmediatelyWhenT9Ready() throws {
    let (table, _) = try makeTempTable("我\t想,要\n")
    let controller = makeController(doubaoStyle: false)
    controller.fakeProxy.text = "我"
    controller.rimeContext.t9SchemaActive = true
    controller.rimeContext.nextWordPredictor.fileTable = table

    controller.syncRimeSchemaWithKeyboardType()

    XCTAssertEqual(controller.rimeContext.predictionCandidates, ["想", "要"])
    XCTAssertEqual(controller.rimeContext.suggestions.map { $0.text }, ["想", "要"])
  }

  @MainActor
  func testSyncRimeSchemaDoesNotSeedInDoubaoStyle() throws {
    let (table, _) = try makeTempTable("我\t想,要\n")
    let controller = makeController(doubaoStyle: true)
    controller.fakeProxy.text = "我"
    controller.rimeContext.t9SchemaActive = true
    controller.rimeContext.nextWordPredictor.fileTable = table

    controller.syncRimeSchemaWithKeyboardType()

    XCTAssertTrue(controller.rimeContext.predictionCandidates.isEmpty)
    XCTAssertTrue(controller.rimeContext.suggestions.isEmpty)
  }

  // MARK: - 幂等与保护

  @MainActor
  func testRepeatedSeedForSameTailIsIdempotent() throws {
    let (table, _) = try makeTempTable("我\t想,要\n")
    let rime = RimeContext()
    rime.t9SchemaActive = true
    rime.nextWordPredictor.fileTable = table

    var emissions = 0
    let cancellable = rime.predictionCandidatesPublished.sink { _ in emissions += 1 }
    defer { cancellable.cancel() }

    rime.seedPredictionsFromDocumentContext("我")
    XCTAssertEqual(rime.predictionCandidates, ["想", "要"])
    XCTAssertEqual(emissions, 1)

    rime.seedPredictionsFromDocumentContext("我")
    XCTAssertEqual(rime.predictionCandidates, ["想", "要"])
    XCTAssertEqual(rime.suggestions.map { $0.text }, ["想", "要"])
    XCTAssertEqual(emissions, 1, "同一词尾重复播种不应再次发布候选")

    // 清掉预测展示后（新输入/退格路径会同时清候选栏）同一词尾可以重新播种。
    rime.clearPredictions()
    rime.suggestions = []
    rime.seedPredictionsFromDocumentContext("我")
    XCTAssertEqual(rime.predictionCandidates, ["想", "要"])
    XCTAssertEqual(emissions, 2)
  }

  @MainActor
  func testSeedDoesNotOverwriteExistingCandidatesOrRunWhileTyping() throws {
    let (table, _) = try makeTempTable("我\t想,要\n")
    let rime = RimeContext()
    rime.t9SchemaActive = true
    rime.nextWordPredictor.fileTable = table

    // 已有非预测候选（Rime 候选）时不覆盖。
    rime.suggestions = [CandidateSuggestion(index: 0, label: "", text: "现成")]
    rime.seedPredictionsFromDocumentContext("我")
    XCTAssertTrue(rime.predictionCandidates.isEmpty)
    XCTAssertEqual(rime.suggestions.map { $0.text }, ["现成"])

    // 已有编码（userInputKey 非空）时不补播。
    rime.suggestions = []
    rime.userInputKey = "ni"
    rime.seedPredictionsFromDocumentContext("我")
    XCTAssertTrue(rime.predictionCandidates.isEmpty)
    XCTAssertTrue(rime.suggestions.isEmpty)

    // 编码清空后可正常播种。
    rime.userInputKey = ""
    rime.seedPredictionsFromDocumentContext("我")
    XCTAssertEqual(rime.predictionCandidates, ["想", "要"])
  }

  // MARK: - 新表优先、旧表回退（运行时路径顺序）

  func testCandidateURLsPreferPiTablePerBuildDirectory() {
    let a = URL(fileURLWithPath: "/tmp/group/build", isDirectory: true)
    let b = URL(fileURLWithPath: "/tmp/shared/build", isDirectory: true)
    let urls = RimeContext.nextWordTableCandidateURLs(buildDirs: [a, b])
    XCTAssertEqual(urls.map { $0.lastPathComponent }, [
      "nextword_pi.tsv", "nextword.tsv",
      "nextword_pi.tsv", "nextword.tsv",
    ])
    XCTAssertEqual(urls[0].deletingLastPathComponent().path, a.path)
    XCTAssertEqual(urls[2].deletingLastPathComponent().path, b.path)
  }
}

private final class ChinesePredictionFakeController: KeyboardInputViewController {
  let fakeProxy = FakeTextDocumentProxy()

  override var mainTextDocumentProxy: UITextDocumentProxy {
    fakeProxy
  }
}
