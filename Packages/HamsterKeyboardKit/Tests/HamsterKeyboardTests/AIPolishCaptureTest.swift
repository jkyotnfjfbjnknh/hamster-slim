//
//  AIPolishCaptureTest.swift
//  HamsterKeyboardKitTests
//
//  AI 润色按句取文/回移纯逻辑单测（3.2.48/b58）。假宿主按真机 b57 坐实模型：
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
  private let sentences: [(start: Int, end: Int)]
  private static let terminators: Set<Character> = ["。", "！", "？", "!", "?"]

  init(text: String, cursor: Int? = nil, boundaryBelongsToPrevious: Bool = false) {
    self.chars = Array(text)
    self.cursor = cursor ?? self.chars.count
    self.boundaryBelongsToPrevious = boundaryBelongsToPrevious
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
    cursor = max(0, min(chars.count, cursor + offset))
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
    maxIterations: Int = 20000
  ) -> (error: AIPolishCursorRestoreError?, steps: Int) {
    var state = AIPolishCursorRestoreState(
      originalBefore: originalBefore,
      originalAfter: originalAfter,
      moved: moved,
      currentBefore: before,
      currentAfter: after)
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
    let error = state.confirmationError(currentBefore: before, currentAfter: after)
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

    let restored = host.runRestore(
      moved: state.totalMoved,
      originalBefore: originalBefore,
      originalAfter: originalAfter)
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
}
