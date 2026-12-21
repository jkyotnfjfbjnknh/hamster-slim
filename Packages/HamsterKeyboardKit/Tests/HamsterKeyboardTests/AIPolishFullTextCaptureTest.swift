//
//  AIPolishFullTextCaptureTest.swift
//  HamsterKeyboardKitTests
//
//  AI 润色无选区全文捕获与安全替换单测（假宿主驱动真实纯逻辑状态机与编排器）：
//  覆盖：
//  - 多句全文（严格按句宿主、全文宿主、部分位移宿主）
//  - 重复句（不误删重复句、不误停在 earlier 相同句）
//  - 宿主滑动窗口重叠（379 字级真实场景、多句窗口与字符半径窗口，记账不虚高不重复）
//  - 光标在中间 / 句界 / 文首
//  - 正好 2000 字放行、超 2000 字（2001）明确拒绝不截断且光标回原位
//  - 替换前原文被改（前文/中段/后文/换文档/出现选区）-> 放弃替换、光标恢复、保留原文
//  - 取文不完整（卡住/不一致/超步数/取消）-> 放弃、绝不返回残文
//

import Foundation
import XCTest

#if canImport(HamsterKeyboardKit)
@testable import HamsterKeyboardKit
#endif

/// 统一假宿主：支持四种真机常见上下文模式。
@MainActor
private final class FakePolishHost: AIPolishTextHost {
  enum WindowMode {
    /// 返回全文 before/after
    case fullDocument
    /// 严格按句切分（标点归前句）；可选边界归前句
    case strictSentence(boundaryBelongsToPrevious: Bool)
    /// 滑动多句窗口：返回光标所在句及其前/后各 `neighborSentences` 句（模拟真机多句重叠窗口）
    case slidingSentences(beforeNeighbors: Int, afterNeighbors: Int)
    /// 滑动字符窗口：最多返回光标前 `beforeLimit` 字、后 `afterLimit` 字
    case slidingChars(beforeLimit: Int, afterLimit: Int)
  }

  var documentID: UUID
  var selectedText: String?
  private var chars: [Character]
  private(set) var cursor: Int
  private let mode: WindowMode
  private let maxEffectiveMove: Int?
  private let terminators: Set<Character> = ["。", "！", "？", "!", "?"]

  /// 故障注入钩子
  var onAdjust: ((Int, FakePolishHost) -> Void)?
  var stuckAfterAdjustCount: Int?
  var cancelAfterAdjustCount: Int?
  var corruptSnapshotOnAdjustCount: Int?
  var adjustCallCount = 0
  private var cancelled = false

  init(
    text: String,
    cursor: Int? = nil,
    mode: WindowMode,
    maxEffectiveMove: Int? = nil,
    documentID: UUID = UUID()
  ) {
    self.chars = Array(text)
    self.cursor = max(0, min(self.chars.count, cursor ?? self.chars.count))
    self.mode = mode
    self.maxEffectiveMove = maxEffectiveMove
    self.documentID = documentID
  }

  var text: String { String(chars) }

  func replaceDocument(with newText: String, cursor newCursor: Int? = nil) {
    chars = Array(newText)
    cursor = max(0, min(chars.count, newCursor ?? chars.count))
  }

  func moveCursor(to newCursor: Int) {
    cursor = max(0, min(chars.count, newCursor))
  }

  func cancel() {
    cancelled = true
  }

  func deleteBackward(times: Int) {
    let n = max(0, min(times, cursor))
    guard n > 0 else { return }
    chars.removeSubrange((cursor - n) ..< cursor)
    cursor -= n
  }

  func insertText(_ inserted: String) {
    let items = Array(inserted)
    chars.insert(contentsOf: items, at: cursor)
    cursor += items.count
  }

  private func computeSentences() -> [(start: Int, end: Int)] {
    guard !chars.isEmpty else { return [(0, 0)] }
    var result: [(Int, Int)] = []
    var start = 0
    for (index, ch) in chars.enumerated() {
      if terminators.contains(ch) {
        result.append((start, index + 1))
        start = index + 1
      }
    }
    if start < chars.count {
      result.append((start, chars.count))
    }
    if result.isEmpty { result.append((0, chars.count)) }
    return result
  }

  private func sentenceIndex(in sentences: [(start: Int, end: Int)], boundaryBelongsToPrevious: Bool) -> Int {
    if chars.isEmpty { return 0 }
    if cursor >= chars.count { return sentences.count - 1 }
    var found = sentences.count - 1
    for (idx, s) in sentences.enumerated() {
      if cursor >= s.start && cursor < s.end {
        found = idx
        break
      }
    }
    if boundaryBelongsToPrevious, found > 0, cursor == sentences[found].start {
      return found - 1
    }
    return found
  }

  var beforeInput: String {
    if let corruptAt = corruptSnapshotOnAdjustCount, adjustCallCount == corruptAt {
      return "突变乱码"
    }
    switch mode {
    case .fullDocument:
      return String(chars[0 ..< cursor])
    case .strictSentence(let prevBoundary):
      let sentences = computeSentences()
      let idx = sentenceIndex(in: sentences, boundaryBelongsToPrevious: prevBoundary)
      let s = sentences[idx]
      let end = min(cursor, s.end)
      return end > s.start ? String(chars[s.start ..< end]) : ""
    case .slidingSentences(let beforeNeighbors, _):
      let sentences = computeSentences()
      let idx = sentenceIndex(in: sentences, boundaryBelongsToPrevious: false)
      let startSent = max(0, idx - beforeNeighbors)
      let start = sentences[startSent].start
      return cursor > start ? String(chars[start ..< cursor]) : ""
    case .slidingChars(let beforeLimit, _):
      let start = max(0, cursor - beforeLimit)
      return cursor > start ? String(chars[start ..< cursor]) : ""
    }
  }

  var afterInput: String {
    if let corruptAt = corruptSnapshotOnAdjustCount, adjustCallCount == corruptAt {
      return "突变尾段"
    }
    switch mode {
    case .fullDocument:
      return String(chars[cursor ..< chars.count])
    case .strictSentence(let prevBoundary):
      let sentences = computeSentences()
      let idx = sentenceIndex(in: sentences, boundaryBelongsToPrevious: prevBoundary)
      let s = sentences[idx]
      let start = max(cursor, s.start)
      return start < s.end ? String(chars[start ..< s.end]) : ""
    case .slidingSentences(_, let afterNeighbors):
      let sentences = computeSentences()
      let idx = sentenceIndex(in: sentences, boundaryBelongsToPrevious: false)
      let endSent = min(sentences.count - 1, idx + afterNeighbors)
      let end = sentences[endSent].end
      return end > cursor ? String(chars[cursor ..< end]) : ""
    case .slidingChars(_, let afterLimit):
      let end = min(chars.count, cursor + afterLimit)
      return end > cursor ? String(chars[cursor ..< end]) : ""
    }
  }

  func adjustCursor(by offset: Int) {
    adjustCallCount += 1
    if let cancelAt = cancelAfterAdjustCount, adjustCallCount == cancelAt {
      cancelled = true
    }
    onAdjust?(adjustCallCount, self)
    if let stuckAt = stuckAfterAdjustCount, adjustCallCount >= stuckAt {
      return
    }
    let effective: Int
    if let maxEffectiveMove {
      effective = max(-maxEffectiveMove, min(maxEffectiveMove, offset))
    } else {
      effective = offset
    }
    cursor = max(0, min(chars.count, cursor + effective))
  }

  func waitForChange(
    fromBefore: String,
    fromAfter: String,
    stepTimeout: TimeInterval,
    deadline: Date, allowSelection: Bool) async -> Bool {
    beforeInput != fromBefore || afterInput != fromAfter
  }

  func canContinue() -> Bool {
    !cancelled
  }
}

@MainActor
final class AIPolishFullTextCaptureTest: XCTestCase {
  // MARK: - 多句全文

  func testMultiSentenceFullTextAcrossAllWindowModes() async throws {
    let text = "第一句是背景说明。第二句说明当前问题！第三句给出处理方案？第四句补充注意事项。第五句收尾。"
    let modes: [FakePolishHost.WindowMode] = [
      .fullDocument,
      .strictSentence(boundaryBelongsToPrevious: false),
      .strictSentence(boundaryBelongsToPrevious: true),
      .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1),
      .slidingSentences(beforeNeighbors: 2, afterNeighbors: 2),
      .slidingChars(beforeLimit: 20, afterLimit: 20),
    ]
    for mode in modes {
      let host = FakePolishHost(text: text, mode: mode)
      let snapshot = try await AIPolishFullTextDriver.captureFullText(host: host)
      XCTAssertEqual(snapshot.fullText, text, "mode=\(mode)")
      XCTAssertEqual(snapshot.beforeText, text, "mode=\(mode)")
      XCTAssertEqual(snapshot.afterText, "", "mode=\(mode)")
      XCTAssertEqual(host.cursor, text.count, "光标未回到文末 mode=\(mode)")
    }
  }

  func testPartialHostEffectiveMoveCapturesExactTextAndRestoresCursor() async throws {
    let text = "今天下午我们一起去开会讨论下周的计划。会议室在三楼东侧。请大家提前五分钟到达。"
    let host = FakePolishHost(
      text: text,
      mode: .strictSentence(boundaryBelongsToPrevious: false),
      maxEffectiveMove: 5)
    let snapshot = try await AIPolishFullTextDriver.captureFullText(host: host)
    XCTAssertEqual(snapshot.fullText, text)
    XCTAssertEqual(host.cursor, text.count)
  }

  // MARK: - 重复句（不得误删，也不得误停在较早的相同句）

  func testDuplicateSentencesAreNeverDedupedOrLost() async throws {
    let text = "重复句子。重复句子。重复句子。最后一句。"
    for mode: FakePolishHost.WindowMode in [
      .fullDocument,
      .strictSentence(boundaryBelongsToPrevious: false),
      .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1),
      .slidingChars(beforeLimit: 18, afterLimit: 18),
    ] {
      let host = FakePolishHost(text: text, mode: mode)
      let snapshot = try await AIPolishFullTextDriver.captureFullText(host: host)
      XCTAssertEqual(snapshot.fullText, text, "mode=\(mode)")
      XCTAssertEqual(snapshot.fullText.count, text.count, "mode=\(mode)")
      XCTAssertEqual(host.cursor, text.count, "mode=\(mode)")
    }
  }

  func testCursorOnMiddleDuplicateSentenceRestoresToExactOccurrence() async throws {
    let prefix = "开头。"
    let dup = "同样的一句话。"
    let text = prefix + dup + dup + dup + "结尾。"
    // 停在第二个重复句的中间（"同样|"）
    let targetCursor = prefix.count + dup.count + 2
    for mode: FakePolishHost.WindowMode in [
      .strictSentence(boundaryBelongsToPrevious: false),
      .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1),
      .slidingChars(beforeLimit: 16, afterLimit: 16),
    ] {
      let host = FakePolishHost(text: text, cursor: targetCursor, mode: mode)
      let snapshot = try await AIPolishFullTextDriver.captureFullText(host: host)
      XCTAssertEqual(snapshot.fullText, text, "mode=\(mode)")
      XCTAssertEqual(snapshot.beforeText, String(text.prefix(targetCursor)), "mode=\(mode)")
      XCTAssertEqual(host.cursor, targetCursor, "光标停错了重复句 mode=\(mode)")
    }
  }

  // MARK: - 宿主滑动窗口重叠（379 字级真实回归）

  func testSlidingWindow379CharsNoInflationNoDuplicate() async throws {
    let sentences = [
      "今天真机测试发现输入法在长文本场景下取文结果异常膨胀，明明只有三百多字却涨到接近两千字上限。",
      "日志坐实宿主返回的并不是严格单句，而是包含多句且随着光标不断滑动的上下文窗口，前插整句必然造成重叠重复拼接。",
      "此外在全选文本时宿主只会把首尾句拼接在一起，中间的句子会直接丢失，因此绝不能依赖全选拿全文。",
      "新方案不再做整句前插和启发式去重，而是严格按每一步真实跨越的字符增量记录左右两侧正文。",
      "这样一来无论宿主返回单句、多句重叠窗口还是全文快照，只要前后帧能够自洽证明位移和跨越文本，捕获长度就永远严格等于真实位移。",
      "遇到连续重复的句子也不会被误删，恢复光标时还会沿着已捕获文本逐片核对字符内容，避免停错位置。",
      "超过两千字上限时明确拒绝润色且绝不截断，替换前必须重捕获并与原文逐字全等才允许执行删除和插入。",
    ]
    var text = sentences.joined()
    // 补足到与真机 379 字相同规模的真实非周期收尾句
    text += "最后一条补充记录用于核对长文本在滑动窗口边界处的拼接准确性与光标回位了。"
    XCTAssertEqual(text.count, 379)
    let expectedLen = text.count

    // 模拟最棘手的滑动多句窗口：前看 2 句、后看 1 句
    let host = FakePolishHost(
      text: text,
      mode: .slidingSentences(beforeNeighbors: 2, afterNeighbors: 1))
    let snapshot = try await AIPolishFullTextDriver.captureFullText(host: host)
    XCTAssertEqual(snapshot.fullText, text)
    XCTAssertEqual(snapshot.beforeText.count, expectedLen)
    XCTAssertEqual(host.cursor, expectedLen)

    // 再测字符半径滑动窗口（前 40 字、后 30 字，边界不断滑动）
    let charHost = FakePolishHost(
      text: text,
      mode: .slidingChars(beforeLimit: 40, afterLimit: 30))
    let charSnapshot = try await AIPolishFullTextDriver.captureFullText(host: charHost)
    XCTAssertEqual(charSnapshot.fullText, text)
    XCTAssertEqual(charSnapshot.beforeText.count, expectedLen)
    XCTAssertEqual(charHost.cursor, expectedLen)
  }

  // MARK: - 光标在中间 / 句界 / 文首

  func testCursorInMiddleAndSentenceBoundaryAndStart() async throws {
    let text = "第一句内容。第二句内容比较长一些。第三句收尾！"
    let positions = [
      0,                          // 文首
      3,                          // 第一句内部
      "第一句内容。".count,         // 句界（两句之间）
      "第一句内容。第二句".count,    // 中间句内部
      "第一句内容。第二句内容比较长一些。".count, // 最后一句前
    ]
    for pos in positions {
      for mode: FakePolishHost.WindowMode in [
        .fullDocument,
        .strictSentence(boundaryBelongsToPrevious: false),
        .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1),
        .slidingChars(beforeLimit: 18, afterLimit: 18),
      ] {
        let host = FakePolishHost(text: text, cursor: pos, mode: mode)
        let snapshot = try await AIPolishFullTextDriver.captureFullText(host: host)
        XCTAssertEqual(snapshot.fullText, text, "pos=\(pos) mode=\(mode)")
        XCTAssertEqual(snapshot.beforeText.count, pos, "pos=\(pos) mode=\(mode)")
        XCTAssertEqual(snapshot.afterText.count, text.count - pos, "pos=\(pos) mode=\(mode)")
        XCTAssertEqual(host.cursor, pos, "光标未回到原位 pos=\(pos) mode=\(mode)")
      }
    }
  }

  // MARK: - 2000 字边界与超限拒绝不截断

  func testExactly2000CharactersAccepted() async throws {
    let text = (0 ..< 200).map { String(format: "第%03d句测试内容。", $0) }.joined()
    XCTAssertEqual(text.count, 2000)

    let host = FakePolishHost(
      text: text,
      cursor: 1234,
      mode: .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1))
    let snapshot = try await AIPolishFullTextDriver.captureFullText(host: host)
    XCTAssertEqual(snapshot.fullText, text)
    XCTAssertEqual(snapshot.fullText.count, 2000)
    XCTAssertEqual(host.cursor, 1234)
  }

  func testPeriodicIdenticalWindowFailsSafeWithoutCorruptingText() async {
    // 信息论不可区分场景：全文全是完全相同的 10 字句且窗口半径小于单次步长，
    // 跨句后宿主返回逐字相同的快照 -> 安全中止、绝不输出错位残文。
    let text = String(repeating: "测试十个汉字的句子。", count: 20)
    let host = FakePolishHost(
      text: text,
      cursor: 100,
      mode: .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1))
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: host)
      XCTFail("不可区分重复窗口应安全中止")
    } catch let error as AIPolishFullTextError {
      XCTAssertTrue([.timeout, .incomplete, .inconsistent, .restoreFailed].contains(error))
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(host.text, text)
  }

  func testOver2000CharactersRejectedWithoutTruncationAndCursorRestored() async {
    let text = (0 ..< 200).map { String(format: "第%03d句测试内容。", $0) }.joined() + "超" // 2001 chars
    XCTAssertEqual(text.count, 2001)

    // 1) 全文宿主：初始可见即超限，零次移动光标直接拒绝
    let fullHost = FakePolishHost(text: text, mode: .fullDocument)
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: fullHost)
      XCTFail("应抛出 tooLong")
    } catch let error as AIPolishFullTextError {
      XCTAssertEqual(error, .tooLong)
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(fullHost.adjustCallCount, 0)
    XCTAssertEqual(fullHost.cursor, 2001)

    // 2) 严格按句宿主，光标在文末：左扫超 2000 拒绝并恢复光标
    let sentHost = FakePolishHost(
      text: text,
      mode: .strictSentence(boundaryBelongsToPrevious: false))
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: sentHost)
      XCTFail("应抛出 tooLong")
    } catch let error as AIPolishFullTextError {
      XCTAssertEqual(error, .tooLong)
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(sentHost.cursor, 2001)

    // 3) 光标在中间（2000 在左 + 1 在右）：右扫超限拒绝并恢复光标
    let midHost = FakePolishHost(
      text: text,
      cursor: 2000,
      mode: .strictSentence(boundaryBelongsToPrevious: false))
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: midHost)
      XCTFail("应抛出 tooLong")
    } catch let error as AIPolishFullTextError {
      XCTAssertEqual(error, .tooLong)
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(midHost.cursor, 2000)
  }

  // MARK: - 替换前原文被改 -> 放弃替换、保留原文

  func testVerifyAndPrepareReplaceAbortsWhenOriginalModified() async throws {
    let original = "第一句保持不变。中间这一句将被修改。最后一句保持不变。"
    let modes: [FakePolishHost.WindowMode] = [
      .strictSentence(boundaryBelongsToPrevious: false),
      .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1),
    ]
    let mutations: [(name: String, newText: String, cursor: Int)] = [
      ("前文被改", "第一句已经改了。中间这一句将被修改。最后一句保持不变。", original.count),
      ("中段被改", "第一句保持不变。中间这一句真的改了。最后一句保持不变。", original.count),
      ("文末追加", original + "多出。", original.count),
      ("文末删减", String(original.dropLast(2)), original.count - 2),
      ("光标在中后文被改", "第一句保持不变。中间这一句将被修改。最后一句变啦啦。", 12),
    ]

    for mode in modes {
      for m in mutations {
        let host = FakePolishHost(text: m.newText, cursor: m.cursor, mode: mode)
        let prep = try await AIPolishFullTextDriver.verifyAndPrepareReplace(
          host: host,
          originalFullText: original,
          expectedDocumentID: host.documentID)
        switch prep {
        case .abortedTextChanged(let cursorRestored):
          XCTAssertTrue(cursorRestored, "光标未恢复: \(m.name) mode=\(mode)")
        case .readyToReplace:
          XCTFail("不应允许替换: \(m.name) mode=\(mode)")
        }
        XCTAssertEqual(host.text, m.newText, "原文不应被改动: \(m.name)")
        XCTAssertEqual(host.cursor, m.cursor, "光标应回原位: \(m.name)")
      }
    }
  }

  func testVerifyAndPrepareReplaceAbortsOnSelectionOrDocumentChange() async throws {
    let original = "今天开会讨论需求。大家准时参加。"
    let host = FakePolishHost(
      text: original,
      cursor: 5,
      mode: .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1))
    let expectedDoc = host.documentID

    // 出现选区
    host.selectedText = "今天"
    do {
      _ = try await AIPolishFullTextDriver.verifyAndPrepareReplace(
        host: host,
        originalFullText: original,
        expectedDocumentID: expectedDoc)
      XCTFail("有选区时应拒绝替换")
    } catch let error as AIPolishFullTextError {
      XCTAssertEqual(error, .inconsistent)
    }
    XCTAssertEqual(host.text, original)

    // 切换文档
    host.selectedText = nil
    host.documentID = UUID()
    do {
      _ = try await AIPolishFullTextDriver.verifyAndPrepareReplace(
        host: host,
        originalFullText: original,
        expectedDocumentID: expectedDoc)
      XCTFail("换文档时应拒绝替换")
    } catch let error as AIPolishFullTextError {
      XCTAssertEqual(error, .inconsistent)
    }
    XCTAssertEqual(host.text, original)
  }

  func testVerifyAndPrepareReplaceSucceedsAndReplacesCleanlyFromMiddleCursor() async throws {
    let original = "第一句有点啰嗦。第二句也需要整理。第三句收尾。"
    let polished = "第一句精简。第二句清晰。第三句收尾。"
    let host = FakePolishHost(
      text: original,
      cursor: 9, // 在第二句开头附近
      mode: .slidingSentences(beforeNeighbors: 1, afterNeighbors: 1))
    let prep = try await AIPolishFullTextDriver.verifyAndPrepareReplace(
      host: host,
      originalFullText: original,
      expectedDocumentID: host.documentID)
    guard case .readyToReplace(let recaptured) = prep else {
      return XCTFail("预期 readyToReplace，实际 \(prep)")
    }
    XCTAssertEqual(recaptured.fullText, original)
    XCTAssertTrue(recaptured.endedAtDocumentEnd)
    XCTAssertEqual(host.cursor, original.count)

    host.deleteBackward(times: original.count)
    host.insertText(polished)
    XCTAssertEqual(host.text, polished)
    XCTAssertEqual(host.cursor, polished.count)
  }

  // MARK: - 取文不完整时放弃

  func testIncompleteCaptureStuckInconsistentCancelledAndStepLimitAbort() async {
    let text = "第一句内容很长用来测试中途故障。第二句内容同样需要扫描。第三句收尾。"

    // 1) 中途卡住（非边界无位移）
    let stuckHost = FakePolishHost(
      text: text,
      mode: .strictSentence(boundaryBelongsToPrevious: false))
    stuckHost.stuckAfterAdjustCount = 2
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: stuckHost)
      XCTFail("卡住时应抛出错误")
    } catch let error as AIPolishFullTextError {
      XCTAssertTrue([.timeout, .incomplete, .restoreFailed].contains(error), "实际错误: \(error)")
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(stuckHost.text, text)

    // 2) 中途快照突变（不一致）
    let corruptHost = FakePolishHost(
      text: text,
      mode: .strictSentence(boundaryBelongsToPrevious: false))
    corruptHost.corruptSnapshotOnAdjustCount = 2
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: corruptHost)
      XCTFail("快照不一致时应抛出错误")
    } catch let error as AIPolishFullTextError {
      XCTAssertTrue([.inconsistent, .restoreFailed].contains(error), "实际错误: \(error)")
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(corruptHost.text, text)

    // 3) 中途取消：必须放弃捕获且恢复光标回原位
    let cancelHost = FakePolishHost(
      text: text,
      mode: .strictSentence(boundaryBelongsToPrevious: false))
    cancelHost.cancelAfterAdjustCount = 2
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: cancelHost)
      XCTFail("取消时应抛出 cancelled")
    } catch let error as AIPolishFullTextError {
      XCTAssertEqual(error, .cancelled)
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(cancelHost.cursor, text.count)
    XCTAssertEqual(cancelHost.text, text)

    // 4) 单向扫描步数上限
    var scanner = AIPolishDirectionalScanner(
      direction: .left,
      initialBefore: "abcdefghij",
      initialAfter: "",
      maxCharacters: 2000,
      maxSteps: 1,
      stepOffset: 2)
    let step = scanner.applyStep(newBefore: "abcdefgh", newAfter: "ij", requested: 2)
    XCTAssertEqual(step, .advanced(distance: 2, crossed: "ij"))
    XCTAssertFalse(scanner.isComplete)
    XCTAssertEqual(scanner.failure, .incomplete)

    // 5) 中途出现选区：放弃捕获且恢复光标回原位（b87 回归）
    let selectionHost = FakePolishHost(
      text: text,
      mode: .strictSentence(boundaryBelongsToPrevious: false))
    selectionHost.onAdjust = { count, host in
      if count == 2 { host.selectedText = "选" }
    }
    do {
      _ = try await AIPolishFullTextDriver.captureFullText(host: selectionHost)
      XCTFail("中途出现选区时应抛出 inconsistent")
    } catch let error as AIPolishFullTextError {
      XCTAssertEqual(error, .inconsistent)
    } catch {
      XCTFail("意外错误: \(error)")
    }
    XCTAssertEqual(selectionHost.cursor, text.count)
    XCTAssertEqual(selectionHost.text, text)
  }

  // MARK: - 步进解析器不变量与边界

  func testStepAnalyzerRejectsEmptyNewAfterAtLeftBoundaryAndPreservesInvariants() {
    // 句首左移 1 格但宿主返回空 after -> 不确定，必须报 inconsistent
    let bad = AIPolishStepAnalyzer.analyzeLeftStep(
      oldBefore: "",
      oldAfter: "后一句。",
      newBefore: "前一句",
      newAfter: "",
      requested: 1)
    if case .inconsistent = bad {
      // ok
    } else {
      XCTFail("预期 inconsistent，实际 \(bad)")
    }

    // 滑动窗口左移 4 格，远端截断了旧 after，仍能准确求出跨越文本
    let slid = AIPolishStepAnalyzer.analyzeLeftStep(
      oldBefore: "第三句。",
      oldAfter: "第四句。",
      newBefore: "第一句。第二句。",
      newAfter: "第三句。",
      requested: 4)
    XCTAssertEqual(slid, .advanced(distance: 4, crossed: "第三句。"))
  }

  func testCursorReturnerRejectsContentMismatchEvenIfSnapshotMatches() {
    var returner = AIPolishCursorReturner(
      direction: .right,
      expectedText: "甲乙丙丁",
      currentBefore: "",
      currentAfter: "甲乙丙丁",
      targetBefore: "甲乙丙丁",
      targetAfter: "")
    let res = returner.applyStep(newBefore: "甲X丙丁", newAfter: "", requested: 4)
    if case .inconsistent = res {
      // ok
    } else {
      XCTFail("预期 contentMismatch，实际 \(res)")
    }
    XCTAssertFalse(returner.isRestored)
    XCTAssertEqual(returner.failure, .restoreFailed)
  }
}
