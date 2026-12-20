//
//  AIPolishCaptureTest.swift
//  HamsterKeyboardKitTests
//
//  AI 润色按句取文/回移纯逻辑单测（3.2.50/b60）。假宿主按真机 b57 坐实模型：
//  documentContextBeforeInput/AfterInput 只给当前句；跨句给新句；
//  selectedText 可模拟首尾句双空格拼接。只测纯逻辑状态机，不依赖 UIKit。
//

import Foundation
import XCTest

@testable import HamsterKeyboardKit

/// 按句截断的假宿主：句子以 。！？!? 结尾（标点归前句），光标移动是普通
/// Character 偏移；before/after 只返回光标所在当前句的前后缀。
private final class FakeSentenceHost {
  private var chars: [Character]
  private(set) var cursor: Int
  private let boundaryBelongsToPrevious: Bool
  private let maxEffectiveMove: Int?
  private let sentences: [(start: Int, end: Int)]
  private static let terminators: Set<Character> = ["。", "！", "？", "!", "?"]

  init(
    text: String,
    cursor: Int? = nil,
    boundaryBelongsToPrevious: Bool = false,
    maxEffectiveMove: Int? = nil
  ) {
    self.chars = Array(text)
    self.cursor = cursor ?? self.chars.count
    self.boundaryBelongsToPrevious = boundaryBelongsToPrevious
    self.maxEffectiveMove = maxEffectiveMove
    self.sentences = Self.computeSentences(self.chars)
  }

  private static func computeSentences(_ chars: [Character]) -> [(start: Int, end: Int)] {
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

  private func currentSentenceIndex() -> Int {
    if chars.isEmpty { return 0 }
    if cursor >= chars.count { return sentences.count - 1 }
    var found = sentences.count - 1
    for (index, sentence) in sentences.enumerated() {
      if cursor >= sentence.start && cursor < sentence.end {
        found = index
        break
      }
    }
    if boundaryBelongsToPrevious,
       found > 0,
       cursor == sentences[found].start {
      return found - 1
    }
    return found
  }

  var before: String {
    let sentence = sentences[currentSentenceIndex()]
    let end = min(cursor, sentence.end)
    guard end > sentence.start else { return "" }
    return String(chars[sentence.start..<end])
  }

  var after: String {
    let sentence = sentences[currentSentenceIndex()]
    let start = max(cursor, sentence.start)
    guard start < sentence.end else { return "" }
    return String(chars[start..<sentence.end])
  }

  func adjust(by offset: Int) {
    let effective: Int
    if let maxEffectiveMove {
      effective = max(-maxEffectiveMove, min(maxEffectiveMove, offset))
    } else {
      effective = offset
    }
    cursor = max(0, min(chars.count, cursor + effective))
  }

  /// 与控制器同口径驱动真实 AIPolishCaptureState。
  func runCapture(maxIterations: Int = 20000) -> AIPolishCaptureState {
    var state = AIPolishCaptureState(before: before, after: after)
    var iterations = 0
    while state.shouldContinue {
      iterations += 1
      if iterations > maxIterations { break }
      let oldBefore = state.lastBefore
      let requested: Int
      if oldBefore.isEmpty {
        requested = 1
      } else {
        requested = min(AIPolishCaptureState.stepOffset, max(1, oldBefore.count))
      }
      adjust(by: -requested)
      let outcome = state.applyStep(
        newBefore: before,
        newAfter: after,
        requestedLeftOffset: requested)
      switch outcome {
      case .advanced:
        break
      case .reachedStart, .noMovement, .inconsistent:
        return state
      }
    }
    return state
  }

  /// 与控制器同口径驱动真实 AIPolishCursorRestoreState。
  func runRestore(
    moved: Int,
    originalBefore: String,
    originalAfter: String,
    requiresDistanceConfirmation: Bool = false,
    maxIterations: Int = 20000
  ) -> (error: AIPolishCursorRestoreError?, steps: Int) {
    var state = AIPolishCursorRestoreState(
      originalBefore: originalBefore,
      originalAfter: originalAfter,
      moved: moved,
      currentBefore: before,
      currentAfter: after,
      requiresDistanceConfirmation: requiresDistanceConfirmation)
    var iterations = 0
    while state.shouldContinue {
      iterations += 1
      if iterations > maxIterations { break }
      let requested = state.nextRequestedOffset
      adjust(by: requested)
      let outcome = state.applyStep(
        newBefore: before,
        newAfter: after,
        requestedRightOffset: requested)
      switch outcome {
      case .advanced:
        break
      case .noMovement, .inconsistent:
        return (state.failure ?? state.confirmationError(
          currentBefore: before, currentAfter: after), state.steps)
      }
    }
    let error = state.failure ?? state.confirmationError(currentBefore: before, currentAfter: after)
    return (error, state.steps)
  }
}

final class AIPolishCaptureTest: XCTestCase {
  private func assertFullCaptureAndRestore(
    text: String,
    boundaryBelongsToPrevious: Bool = false,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    let host = FakeSentenceHost(
      text: text,
      boundaryBelongsToPrevious: boundaryBelongsToPrevious)
    let originalBefore = host.before
    let originalAfter = host.after
    let originalCursor = host.cursor
    let state = host.runCapture()
    XCTAssertEqual(state.capturedText, text, "captured should equal full text", file: file, line: line)
    XCTAssertTrue(state.isComplete, "capture should reach document start", file: file, line: line)
    XCTAssertFalse(state.isTruncated, "capture should not be truncated", file: file, line: line)
    XCTAssertEqual(state.totalMoved, originalCursor, file: file, line: line)
    XCTAssertEqual(state.totalMoved, state.capturedText.count, file: file, line: line)

    let ambiguous = AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: state.capturedText,
      originalBefore: originalBefore,
      originalAfter: originalAfter)
    let restored = host.runRestore(
      moved: state.totalMoved,
      originalBefore: originalBefore,
      originalAfter: originalAfter,
      requiresDistanceConfirmation: ambiguous)
    XCTAssertNil(restored.error, "restore should double-confirm", file: file, line: line)
    XCTAssertEqual(host.cursor, originalCursor, "cursor should return to origin", file: file, line: line)
    XCTAssertEqual(host.before, originalBefore, file: file, line: line)
    XCTAssertEqual(host.after, originalAfter, file: file, line: line)
  }

  func testThreeSentenceFullTextAndRestore() {
    assertFullCaptureAndRestore(text: "第一句。第二句。第三句。")
    assertFullCaptureAndRestore(text: "第一句。第二句。第三句。", boundaryBelongsToPrevious: true)
  }

  func testFiveSentenceFullTextAndRestore() {
    let text = "第一句话写得比较长一些用来测试分段左移。"
      + "第二句话也写得长一点点方便验证。"
      + "第三句话继续写长一些内容。"
      + "第四句话同样长一些。"
      + "第五句话结束。"
    assertFullCaptureAndRestore(text: text)
    assertFullCaptureAndRestore(text: text, boundaryBelongsToPrevious: true)
  }

  func testSevenSentenceLongTextAbout280FullCaptureAndRestore() {
    let text = "第一句话写得比较长一些用来测试分段左移和跨句取文是否稳定可靠并且记账准确无误不会虚高。"
      + "第二句话也写得长一点点方便验证回移记账不会虚高而且每一步都能对得上实际位移和剩余量。"
      + "第三句话继续写长一些内容让总字数接近两百八十并且包含逗号，测试句内移动与跨句衔接。"
      + "第四句话同样长一些并且包含多种标点，确认句界标点归属不会影响取文和回移的双确认。"
      + "第五句话再加一些文字确保每句长度都不一样让取文步骤更接近真机上的长文本与日志长度。"
      + "第六句话继续补充内容让取文步骤多一些并且回移时经过多个句界也不出错并且不误判。"
      + "第七句话结束全文，总字数接近两百八十，回移双确认成功即可。"
    XCTAssertEqual(text.count, 275)
    assertFullCaptureAndRestore(text: text)
    assertFullCaptureAndRestore(text: text, boundaryBelongsToPrevious: true)
    let host = FakeSentenceHost(text: text)
    let state = host.runCapture()
    XCTAssertEqual(state.totalMoved, state.capturedText.count)
  }

  func testCrossSentenceRestoreCountsRequestedOneNotNewBeforeLength() {
    // b58 真机：句末 after 空右移 1 格，宿主新快照 before 可能含整句甚至多句；
    // 真实位移只能是请求的 1 格，不能拿 newBefore.count 充位移。
    var state = AIPolishCursorRestoreState(
      originalBefore: "最后一句。",
      originalAfter: "尾",
      moved: 120,
      currentBefore: "倒数第二句。",
      currentAfter: "")
    let outcome = state.applyStep(
      newBefore: "倒数第二句。最后一句。",
      newAfter: "尾",
      requestedRightOffset: 1)
    XCTAssertEqual(outcome, .advanced(realDisplacement: 1))
    XCTAssertEqual(state.restored, 1)
    XCTAssertEqual(state.remaining, 119)
  }

  func testRestoreStopsOnDoubleConfirmationBeforeRemainingZero() {
    // 到文末 after 空且 before 以 originalBefore 结尾即视为回位，
    // 即使 remaining 仍 > 0 也必须停并判成功。
    let state = AIPolishCursorRestoreState(
      originalBefore: "最后一句。",
      originalAfter: "",
      moved: 120,
      currentBefore: "倒数第二句。最后一句。",
      currentAfter: "")
    XCTAssertFalse(state.shouldContinue)
    XCTAssertNil(state.confirmationError(
      currentBefore: "倒数第二句。最后一句。",
      currentAfter: ""))
    XCTAssertEqual(state.remaining, 120)
  }

  func testRepeatedTargetSentenceMustNotRestoreToEarlierOccurrence() {
    let text = "请大家准时参加。中间还有其他内容。请大家准时参加。"
    let host = FakeSentenceHost(
      text: text,
      boundaryBelongsToPrevious: true)
    let originalBefore = host.before
    let originalAfter = host.after
    let originalCursor = host.cursor

    let capture = host.runCapture()
    XCTAssertTrue(capture.isComplete)
    XCTAssertEqual(capture.capturedText, text)

    let ambiguous = AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: capture.capturedText,
      originalBefore: originalBefore,
      originalAfter: originalAfter)
    XCTAssertTrue(ambiguous)

    let restored = host.runRestore(
      moved: capture.totalMoved,
      originalBefore: originalBefore,
      originalAfter: originalAfter,
      requiresDistanceConfirmation: ambiguous)
    XCTAssertNil(restored.error)
    XCTAssertEqual(host.cursor, originalCursor, "不能把第一句末尾误认为全文末尾")
    XCTAssertEqual(host.before, originalBefore)
    XCTAssertEqual(host.after, originalAfter)
  }

  func testAmbiguousTargetRequiresNonemptyRepeatedSuffixAndEmptyAfter() {
    XCTAssertTrue(AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: "A。B。A。",
      originalBefore: "A。",
      originalAfter: ""))
    XCTAssertFalse(AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: "A。B。C。",
      originalBefore: "C。",
      originalAfter: ""))
    XCTAssertFalse(AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: "A。A。B。",
      originalBefore: "A。",
      originalAfter: ""))
    XCTAssertFalse(AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: "A。B。A。",
      originalBefore: "A。",
      originalAfter: "后文"))
    XCTAssertFalse(AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: "A。B。A。",
      originalBefore: "",
      originalAfter: ""))
  }

  func testUniqueTargetCanStillConfirmBeforeDistanceReachesZero() {
    let state = AIPolishCursorRestoreState(
      originalBefore: "最后一句。",
      originalAfter: "",
      moved: 120,
      currentBefore: "倒数第二句。最后一句。",
      currentAfter: "",
      requiresDistanceConfirmation: false)
    XCTAssertTrue(state.isConfirmed)
    XCTAssertFalse(state.shouldContinue)
    XCTAssertNil(state.confirmationError(
      currentBefore: "倒数第二句。最后一句。",
      currentAfter: ""))
  }

  func testAmbiguousTargetCannotConfirmWhileDistanceRemains() {
    let state = AIPolishCursorRestoreState(
      originalBefore: "相同句子。",
      originalAfter: "",
      moved: 20,
      currentBefore: "相同句子。",
      currentAfter: "",
      requiresDistanceConfirmation: true)
    XCTAssertFalse(state.isConfirmed)
    XCTAssertTrue(state.shouldContinue)
    XCTAssertFalse(state.isAtOriginal(before: "相同句子。", after: ""))
    XCTAssertEqual(state.confirmationError(
      currentBefore: "相同句子。",
      currentAfter: ""), .notRestored)
  }

  func testAmbiguousTargetStillRequiresMatchingSnapshotsAtZeroDistance() {
    let state = AIPolishCursorRestoreState(
      originalBefore: "相同句子。",
      originalAfter: "",
      moved: 0,
      currentBefore: "其他句子。",
      currentAfter: "",
      requiresDistanceConfirmation: true)
    XCTAssertFalse(state.isConfirmed)
    XCTAssertFalse(state.shouldContinue)
    XCTAssertEqual(state.confirmationError(
      currentBefore: "其他句子。",
      currentAfter: ""), .notRestored)
  }

  func testCommaLongText280And2000DoesNotHang() {
    let unit = "这是一段没有句号的测试文本，"
    let comma280 = String(repeating: unit, count: 20)
    XCTAssertGreaterThanOrEqual(comma280.count, 280)
    let host280 = FakeSentenceHost(text: comma280)
    let state280 = host280.runCapture()
    XCTAssertEqual(state280.capturedText, comma280)
    XCTAssertTrue(state280.isComplete)
    XCTAssertFalse(state280.isTruncated)
    XCTAssertLessThanOrEqual(state280.steps, AIPolishCaptureState.maxSteps)
    let restored280 = host280.runRestore(
      moved: state280.totalMoved,
      originalBefore: comma280,
      originalAfter: "")
    XCTAssertNil(restored280.error)
    XCTAssertEqual(host280.cursor, comma280.count)

    let comma2000 = String(String(repeating: unit, count: 200).prefix(2000))
    XCTAssertEqual(comma2000.count, 2000)
    let host2000 = FakeSentenceHost(text: comma2000)
    let state2000 = host2000.runCapture()
    XCTAssertEqual(state2000.capturedText, comma2000)
    XCTAssertTrue(state2000.isComplete)
    XCTAssertFalse(state2000.isTruncated)
    XCTAssertLessThanOrEqual(state2000.steps, AIPolishCaptureState.maxSteps)
    let restored2000 = host2000.runRestore(
      moved: state2000.totalMoved,
      originalBefore: comma2000,
      originalAfter: "")
    XCTAssertNil(restored2000.error)
    XCTAssertEqual(host2000.cursor, comma2000.count)
  }

  func testAdjacentSentencesSharingCharactersAreNotDeduped() {
    let text = "一二三四。三四五。四五。"
    assertFullCaptureAndRestore(text: text)
    assertFullCaptureAndRestore(text: text, boundaryBelongsToPrevious: true)

    let repeated = "哈哈哈。哈哈。哈。"
    assertFullCaptureAndRestore(text: repeated)
  }

  func testSentenceBoundaryPunctuationBelongsToPreviousSentence() {
    let text = "你好！今天？很好。"
    assertFullCaptureAndRestore(text: text)
    assertFullCaptureAndRestore(text: text, boundaryBelongsToPrevious: true)
  }

  func testSharedPrefixBoundaryIsNotMistakenForInSentenceMove() {
    // 前一句恰为后一句前缀（共享字）时，句界跳变仍须前插整句，不能当句内缩短。
    assertFullCaptureAndRestore(text: "哈。哈哈。")
    assertFullCaptureAndRestore(text: "哈。哈哈。", boundaryBelongsToPrevious: true)
  }

  func testPartialHostEffectiveMoveUsesMeasuredDisplacement() {
    let text = "第一句话写得比较长一些用来测试分段左移。"
      + "第二句话也写得长一点点方便验证。"
      + "第三句话继续写长一些内容。"
    let host = FakeSentenceHost(text: text, maxEffectiveMove: 3)
    let originalBefore = host.before
    let originalAfter = host.after
    let originalCursor = host.cursor
    let state = host.runCapture()
    XCTAssertEqual(state.capturedText, text)
    XCTAssertTrue(state.isComplete)
    XCTAssertTrue(state.reachedStart)
    XCTAssertFalse(state.isTruncated)
    XCTAssertEqual(state.totalMoved, state.capturedText.count)
    XCTAssertEqual(state.totalMoved, originalCursor)
    let restored = host.runRestore(
      moved: state.totalMoved,
      originalBefore: originalBefore,
      originalAfter: originalAfter)
    XCTAssertNil(restored.error)
    XCTAssertEqual(host.cursor, originalCursor)
    XCTAssertEqual(host.before, originalBefore)
    XCTAssertEqual(host.after, originalAfter)
  }

  func testCaptureCrossSentenceStepCountsOneNotNewSentenceLength() {
    var state = AIPolishCaptureState(before: "", after: "第三句。")
    let outcome = state.applyStep(
      newBefore: "第二句。第三句。",
      newAfter: "",
      requestedLeftOffset: 1)
    XCTAssertEqual(outcome, .advanced(realDisplacement: 1))
    XCTAssertEqual(state.totalMoved, 1)
    XCTAssertEqual(state.capturedText, "第二句。第三句。")
  }

  func testReachedStartWithConsistentConcatIsCompleteDespiteMovedDrift() {
    // 宿主句内一次多移（requested=2 实测 4）：按请求封顶后 moved 暂时小于 captured，
    // 到文首后仍必须判完整，并把 moved 对齐到 captured 真实长度。
    var state = AIPolishCaptureState(before: "abcdef", after: "")
    let step1 = state.applyStep(
      newBefore: "ab",
      newAfter: "cdef",
      requestedLeftOffset: 2)
    XCTAssertEqual(step1, .advanced(realDisplacement: 2))
    XCTAssertEqual(state.totalMoved, 2)
    XCTAssertEqual(state.capturedText.count, 6)
    let step2 = state.applyStep(
      newBefore: "",
      newAfter: "abcdef",
      requestedLeftOffset: 2)
    XCTAssertEqual(step2, .advanced(realDisplacement: 2))
    let start = state.applyStep(
      newBefore: "",
      newAfter: "abcdef",
      requestedLeftOffset: 1)
    XCTAssertEqual(start, .reachedStart)
    XCTAssertTrue(state.reachedStart)
    XCTAssertTrue(state.isComplete)
    XCTAssertFalse(state.isTruncated)
    XCTAssertEqual(state.totalMoved, state.capturedText.count)
    XCTAssertEqual(state.totalMoved, 6)
  }

  func testCapturePreservesMeasuredMovementBeforeReconcile() {
    var state = AIPolishCaptureState(before: "abcdef", after: "")
    XCTAssertNil(state.measuredMovedBeforeReconcile)
    XCTAssertEqual(state.applyStep(
      newBefore: "ab",
      newAfter: "cdef",
      requestedLeftOffset: 2), .advanced(realDisplacement: 2))
    XCTAssertEqual(state.applyStep(
      newBefore: "",
      newAfter: "abcdef",
      requestedLeftOffset: 2), .advanced(realDisplacement: 2))
    XCTAssertNil(state.measuredMovedBeforeReconcile)
    XCTAssertEqual(state.applyStep(
      newBefore: "",
      newAfter: "abcdef",
      requestedLeftOffset: 1), .reachedStart)
    XCTAssertTrue(state.isComplete)
    XCTAssertEqual(state.measuredMovedBeforeReconcile, 4)
    XCTAssertEqual(state.totalMoved, 6)
    XCTAssertEqual(state.capturedText.count, 6)

    state.markReachedStart()
    XCTAssertEqual(state.measuredMovedBeforeReconcile, 4)
    XCTAssertEqual(state.totalMoved, 6)
  }

  func testCaptureRejectsZeroRequestedOffsetAtSentenceStart() {
    var state = AIPolishCaptureState(before: "", after: "下一句。")
    let outcome = state.applyStep(
      newBefore: "上一句。",
      newAfter: "",
      requestedLeftOffset: 0)
    XCTAssertEqual(outcome, .inconsistent)
    XCTAssertEqual(state.totalMoved, 0)
    XCTAssertEqual(state.steps, 0)
    XCTAssertFalse(state.isComplete)
    XCTAssertTrue(state.stoppedByInconsistent)
    XCTAssertFalse(state.concatenationConsistent)
    XCTAssertFalse(state.shouldContinue)
  }

  func testCaptureRejectsInvalidSentenceStartProbeWithoutMarkingComplete() {
    for offset in [-1, 0, 2] {
      var state = AIPolishCaptureState(before: "", after: "下一句。")
      XCTAssertEqual(state.applyStep(
        newBefore: "",
        newAfter: "下一句。",
        requestedLeftOffset: offset), .inconsistent)
      XCTAssertFalse(state.reachedStart)
      XCTAssertFalse(state.isComplete)
      XCTAssertTrue(state.stoppedByInconsistent)
      XCTAssertNil(state.measuredMovedBeforeReconcile)
      XCTAssertEqual(state.totalMoved, 0)
      XCTAssertEqual(state.steps, 0)
    }
  }

  func testCaptureRejectsNonPositiveRequestedOffsetWithinSentence() {
    for offset in [-1, 0] {
      var state = AIPolishCaptureState(before: "正文", after: "")
      XCTAssertEqual(state.applyStep(
        newBefore: "正",
        newAfter: "文",
        requestedLeftOffset: offset), .inconsistent)
      XCTAssertEqual(state.totalMoved, 0)
      XCTAssertEqual(state.steps, 0)
      XCTAssertEqual(state.lastBefore, "正文")
      XCTAssertEqual(state.lastAfter, "")
      XCTAssertTrue(state.stoppedByInconsistent)
      XCTAssertFalse(state.concatenationConsistent)
    }
  }

  func testCaptureAtMiddleOnlyIncludesTextBeforeCursor() {
    let prefix = "这是第一句话。这里是第二句话前半部分"
    let suffix = "，这里是后半部分。"
    let host = FakeSentenceHost(
      text: prefix + suffix,
      cursor: prefix.count)
    let capture = host.runCapture()

    XCTAssertTrue(capture.isComplete)
    XCTAssertEqual(capture.capturedText, prefix)
    XCTAssertNotEqual(capture.capturedText, prefix + suffix)
  }

  func testTrueIncompleteOver2000CharactersStillReportsCaptureIncomplete() {
    // 单句超 2000 字：初始 before 就超限，未到文首必须判不完整。
    let oneLong = String(repeating: "长", count: 2001)
    let singleHost = FakeSentenceHost(text: oneLong)
    let single = singleHost.runCapture()
    XCTAssertFalse(single.reachedStart)
    XCTAssertFalse(single.isComplete)
    XCTAssertTrue(single.isTruncated)
    XCTAssertTrue(single.stoppedByCharacterLimit)

    // 多句总长超 2000 字：取到 2000 上限就停，未到文首必须判不完整。
    let unit = "一二三四五六七八九十。"
    let multi = String(repeating: unit, count: 210)
    XCTAssertGreaterThan(multi.count, AIPolishCaptureState.maxCharacters)
    let multiHost = FakeSentenceHost(text: multi)
    let multiState = multiHost.runCapture()
    XCTAssertFalse(multiState.reachedStart)
    XCTAssertFalse(multiState.isComplete)
    XCTAssertTrue(multiState.isTruncated)
    XCTAssertTrue(multiState.stoppedByCharacterLimit)
    XCTAssertGreaterThan(multiState.capturedText.count, AIPolishCaptureState.maxCharacters)
  }

  // 2026-12-20 真机：宿主 before 含多句、窗口滑动，整句前插重复拼接
  // 使 379 字正文 captured 涨到 1988 撞上限。前插必须去重叠。
  func testPrependingTrimsOverlapWithCaptured() {
    XCTAssertEqual(
      AIPolishCaptureState.prepending("第一句。第二句。", to: "第二句。第三句。"),
      "第一句。第二句。第三句。")
    XCTAssertEqual(
      AIPolishCaptureState.prepending("第一句。第二句。", to: "第二句。"),
      "第一句。第二句。")
    XCTAssertEqual(
      AIPolishCaptureState.prepending("第一句。", to: "第二句。"),
      "第一句。第二句。")
  }
}
