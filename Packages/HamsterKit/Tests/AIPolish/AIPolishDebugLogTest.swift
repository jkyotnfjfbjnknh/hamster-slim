//
//  AIPolishDebugLogTest.swift
//  HamsterKitTests
//
//  AI 润色临时日志版（3.2.50/b60）格式化纯逻辑单测：只验证日志文本拼装与
//  硬伤诊断标记，不改取文/替换行为。坐实宿主行为后下一版随日志一起移除。
//

import Foundation
import XCTest

@testable import HamsterKit

final class AIPolishDebugLogTest: XCTestCase {
  func testHeaderAndTextFieldsQuoteLengthAndFullText() {
    XCTAssertTrue(AIPolishDebugLog.header().contains("3.2.50/b60"))
    XCTAssertTrue(AIPolishDebugLog.header().contains("临时日志版"))

    XCTAssertEqual(AIPolishDebugLog.quote(nil), "<nil>")
    XCTAssertEqual(AIPolishDebugLog.quote("第一句。"), "\"第一句。\"")
    XCTAssertEqual(
      AIPolishDebugLog.textField("before", "第一句。"),
      "before(len=4)=\"第一句。\"")
    XCTAssertEqual(
      AIPolishDebugLog.textField("selected", nil),
      "selected(len=-1)=<nil>")

    // 全文里的换行必须被转义成单行，便于复制发回。
    let escaped = AIPolishDebugLog.quote("a\nb")
    XCTAssertFalse(escaped.contains("\n"))
    XCTAssertEqual(AIPolishDebugLog.textField("x", "a\nb").contains("len=3"), true)
  }

  func testEntryAndInitialSnapshotIncludeLengthsAndFullText() {
    let entry = AIPolishDebugLog.entry(
      source: "fullText",
      selectedText: "",
      before: "第三句。",
      after: nil,
      cursorNote: "beforeLen=4 afterLen=-1 selectedLen=0 selectedIsNil=false contextTotal=4")
    XCTAssertTrue(entry.contains("[entry] source=fullText"))
    XCTAssertTrue(entry.contains("selected(len=0)=\"\""))
    XCTAssertTrue(entry.contains("before(len=4)=\"第三句。\""))
    XCTAssertTrue(entry.contains("after(len=-1)=<nil>"))
    XCTAssertTrue(entry.contains("cursor(beforeLen=4"))

    let initLine = AIPolishDebugLog.initialSnapshot(
      selectedText: nil,
      before: "第一句。第二句。",
      after: "",
      cursorNote: "beforeLen=8 afterLen=0")
    XCTAssertTrue(initLine.contains("[capture-init]"))
    XCTAssertTrue(initLine.contains("selected(len=-1)=<nil>"))
    XCTAssertTrue(initLine.contains("before(len=8)=\"第一句。第二句。\""))
    XCTAssertTrue(initLine.contains("after(len=0)=\"\""))
    XCTAssertTrue(initLine.contains("cursor(beforeLen=8"))
  }

  func testLeftDisplacementRuleSkipsEmptyOldAfterTrap() {
    // 3.2.49/b59 已修硬伤 1：oldAfter 为空时跳过 hasSuffix("") 规则，
    // 落到规则 2（newBefore 是 oldBefore 前缀）。
    XCTAssertEqual(
      AIPolishDebugLog.leftDisplacementRule(
        oldBefore: "第三句。",
        oldAfter: "",
        newBefore: "",
        newAfter: "第一句。",
        requestedLeftOffset: 16),
      "rule2-prefix-oldBefore(d=4)")

    // 正常规则 1（oldAfter 非空）。
    XCTAssertEqual(
      AIPolishDebugLog.leftDisplacementRule(
        oldBefore: "abc",
        oldAfter: "def",
        newBefore: "ab",
        newAfter: "cdef",
        requestedLeftOffset: 1),
      "rule1-suffix-oldAfter(d=1)")

    // 规则 1 差值超限时落到规则 2（newBefore 是 oldBefore 前缀）。
    XCTAssertEqual(
      AIPolishDebugLog.leftDisplacementRule(
        oldBefore: "abcdef",
        oldAfter: "Z",
        newBefore: "abcd",
        newAfter: "xefZ",
        requestedLeftOffset: 2),
      "rule2-prefix-oldBefore(d=2)")

    // 规则 3：句界跳变按 oldBefore 后缀 = newAfter 前缀的重叠匹配。
    XCTAssertEqual(
      AIPolishDebugLog.leftDisplacementRule(
        oldBefore: "abcde",
        oldAfter: "OLD",
        newBefore: "xx",
        newAfter: "dezzz",
        requestedLeftOffset: 16),
      "rule3-boundary-overlap(r=2)")

    XCTAssertEqual(
      AIPolishDebugLog.leftDisplacementRule(
        oldBefore: "abc",
        oldAfter: "OLD",
        newBefore: "zz",
        newAfter: "qqq",
        requestedLeftOffset: 16),
      "none")
    // oldAfter 为空且无前缀/重叠时明确标出已跳过 rule1。
    XCTAssertEqual(
      AIPolishDebugLog.leftDisplacementRule(
        oldBefore: "abc",
        oldAfter: "",
        newBefore: "zz",
        newAfter: "qqq",
        requestedLeftOffset: 16),
      "none(emptyOldAfterSkipped=true)")
    XCTAssertEqual(
      AIPolishDebugLog.leftDisplacementRule(
        oldBefore: "abc",
        oldAfter: "",
        newBefore: "ab",
        newAfter: "c",
        requestedLeftOffset: 0),
      "none(limit=0)")
  }

  func testCaptureDecisionCoversCompleteReasonAndAllStops() {
    let complete = AIPolishDebugLog.captureDecision(
      newBefore: "",
      totalMoved: 4,
      capturedCount: 4,
      isComplete: true,
      stoppedByStepLimit: false,
      stoppedByCharacterLimit: false,
      stoppedByStuck: false,
      stoppedByInconsistent: false)
    XCTAssertEqual(
      complete,
      "complete(reason=newBeforeEmpty&&totalMoved>=captured "
        + "newBeforeEmpty=true totalMoved=4 captured=4 emptyBeforeComplete=true)")

    let already = AIPolishDebugLog.captureDecision(
      newBefore: "x",
      totalMoved: 0,
      capturedCount: 4,
      isComplete: true,
      stoppedByStepLimit: false,
      stoppedByCharacterLimit: false,
      stoppedByStuck: false,
      stoppedByInconsistent: false)
    XCTAssertTrue(already.hasPrefix("complete(reason=stateAlreadyComplete "))
    XCTAssertTrue(already.contains("emptyBeforeComplete=false"))

    let stuck = AIPolishDebugLog.captureDecision(
      newBefore: "x",
      totalMoved: 3,
      capturedCount: 4,
      isComplete: false,
      stoppedByStepLimit: false,
      stoppedByCharacterLimit: false,
      stoppedByStuck: true,
      stoppedByInconsistent: false)
    XCTAssertEqual(
      stuck,
      "stuck(newBeforeEmpty=false totalMoved=3 captured=4 emptyBeforeComplete=false)")

    let inconsistent = AIPolishDebugLog.captureDecision(
      newBefore: "x",
      totalMoved: 3,
      capturedCount: 4,
      isComplete: false,
      stoppedByStepLimit: false,
      stoppedByCharacterLimit: false,
      stoppedByStuck: false,
      stoppedByInconsistent: true)
    XCTAssertTrue(inconsistent.hasPrefix("inconsistent("))

    let stepLimit = AIPolishDebugLog.captureDecision(
      newBefore: "x",
      totalMoved: 3,
      capturedCount: 4,
      isComplete: false,
      stoppedByStepLimit: true,
      stoppedByCharacterLimit: false,
      stoppedByStuck: false,
      stoppedByInconsistent: false)
    XCTAssertTrue(stepLimit.hasPrefix("step-limit("))

    let charLimit = AIPolishDebugLog.captureDecision(
      newBefore: "x",
      totalMoved: 3,
      capturedCount: 4,
      isComplete: false,
      stoppedByStepLimit: false,
      stoppedByCharacterLimit: true,
      stoppedByStuck: false,
      stoppedByInconsistent: false)
    XCTAssertTrue(charLimit.hasPrefix("character-limit("))

    let goOn = AIPolishDebugLog.captureDecision(
      newBefore: "x",
      totalMoved: 0,
      capturedCount: 4,
      isComplete: false,
      stoppedByStepLimit: false,
      stoppedByCharacterLimit: false,
      stoppedByStuck: false,
      stoppedByInconsistent: false)
    XCTAssertTrue(goOn.hasPrefix("continue("))
  }

  func testCaptureStepAndFinishIncludeAllFields() {
    let decision = AIPolishDebugLog.captureDecision(
      newBefore: "",
      totalMoved: 4,
      capturedCount: 4,
      isComplete: true,
      stoppedByStepLimit: false,
      stoppedByCharacterLimit: false,
      stoppedByStuck: false,
      stoppedByInconsistent: false)
    let step = AIPolishDebugLog.captureStep(
      step: 1,
      stepsAdvanced: 1,
      requestedLeftOffset: 16,
      oldBefore: "第三句。",
      oldAfter: "",
      newBefore: "",
      newAfter: "第一句。",
      realDisplacement: 4,
      totalMoved: 4,
      capturedText: "第三句。",
      outcome: "advanced",
      decision: decision,
      extra: 0,
      displacementRule: "rule1-suffix-oldAfter(d=4 emptyOldAfterTrap=true)")

    XCTAssertTrue(step.contains("[capture-step attempt=1 steps=1] req=-16"))
    XCTAssertTrue(step.contains("oldBefore(len=4)=\"第三句。\""))
    XCTAssertTrue(step.contains("oldAfter(len=0)=\"\""))
    XCTAssertTrue(step.contains("newBefore(len=0)=\"\""))
    XCTAssertTrue(step.contains("newAfter(len=4)=\"第一句。\""))
    XCTAssertTrue(step.contains("real=4 rule=rule1-suffix-oldAfter(d=4 emptyOldAfterTrap=true)"))
    XCTAssertTrue(step.contains("totalMoved=4 extra=0"))
    XCTAssertTrue(step.contains("outcome=advanced"))
    XCTAssertTrue(step.contains("captured(len=4)=\"第三句。\""))
    XCTAssertTrue(step.contains("decision=complete(reason=newBeforeEmpty&&totalMoved>=captured"))

    let finish = AIPolishDebugLog.captureFinish(
      capturedText: "第三句。",
      isComplete: true,
      isTruncated: false,
      reachedStart: true,
      totalMoved: 4,
      steps: 1,
      failure: nil,
      initialBeforeEmpty: false)
    XCTAssertTrue(finish.contains("[capture-finish] captured(len=4)=\"第三句。\""))
    XCTAssertTrue(finish.contains("isComplete=true isTruncated=false reachedStart=true"))
    XCTAssertTrue(finish.contains("initialBeforeEmpty=false"))
    XCTAssertTrue(finish.contains("totalMoved=4 steps=1 failure=none"))
    XCTAssertTrue(finish.contains("moved=4 capturedLen=4"))

    let failed = AIPolishDebugLog.captureFinish(
      capturedText: "第三句。",
      isComplete: false,
      isTruncated: true,
      reachedStart: false,
      totalMoved: 3,
      steps: 3,
      failure: "incomplete",
      initialBeforeEmpty: true)
    XCTAssertTrue(failed.contains("initialBeforeEmpty=true"))
    XCTAssertTrue(failed.contains("reachedStart=false"))
    XCTAssertTrue(failed.contains("failure=incomplete"))
  }

  func testRestoreStepAndConfirmation() {
    let start = AIPolishDebugLog.restoreStart(
      moved: 4,
      currentBefore: "",
      currentAfter: "第一句。",
      originalBefore: "第三句。",
      originalAfter: "")
    XCTAssertTrue(start.contains("[restore-start] moved=4"))
    XCTAssertTrue(start.contains("currentBefore(len=0)=\"\""))
    XCTAssertTrue(start.contains("originalBefore(len=4)=\"第三句。\""))

    let step = AIPolishDebugLog.restoreStep(
      step: 1,
      requestedRightOffset: 4,
      oldBefore: "",
      oldAfter: "第一句。",
      newBefore: "第一句。",
      newAfter: "",
      realRightDisplacement: 4,
      restored: 4,
      remaining: 0,
      outcome: "advanced")
    XCTAssertTrue(step.contains("[restore-step step=1] req=+4"))
    XCTAssertTrue(step.contains("oldBefore(len=0)=\"\""))
    XCTAssertTrue(step.contains("newBefore(len=4)=\"第一句。\""))
    XCTAssertTrue(step.contains("real=4 restored=4 remaining=0 outcome=advanced"))

    let ok = AIPolishDebugLog.restoreConfirmation(
      errorText: nil,
      currentBefore: "第三句。",
      currentAfter: "",
      originalBefore: "第三句。",
      originalAfter: "")
    XCTAssertTrue(ok.contains("[restore-confirm] result=OK beforeMatch=true afterMatch=true"))

    let bad = AIPolishDebugLog.restoreConfirmation(
      errorText: "notRestored",
      currentBefore: "第一句。",
      currentAfter: "",
      originalBefore: "第三句。",
      originalAfter: "")
    XCTAssertTrue(bad.contains("[restore-confirm] result=notRestored beforeMatch=false afterMatch=true"))
  }

  func testSentWorkerReplacePrecheckAppliedFailureAndJoin() {
    let sent = AIPolishDebugLog.textEvent("sent", text: "第一句。第二句。第三句。")
    XCTAssertTrue(sent.hasPrefix("[sent] text(len=12)="))
    XCTAssertTrue(sent.contains("第一句。第二句。第三句。"))

    let result = AIPolishDebugLog.textEvent("worker-result", text: "润色后")
    XCTAssertTrue(result.hasPrefix("[worker-result] text(len=3)="))

    let selectionCheck = AIPolishDebugLog.replacePrecheck(
      source: "selection",
      original: "原文",
      current: "原文",
      passed: true)
    XCTAssertTrue(selectionCheck.contains("[replace-precheck] source=selection passed=true"))
    XCTAssertTrue(selectionCheck.contains("equal=true suffixMatch=true"))

    let fullCheck = AIPolishDebugLog.replacePrecheck(
      source: "fullText",
      original: "第一句。第三句。",
      current: "第三句。",
      passed: true)
    XCTAssertTrue(fullCheck.contains("source=fullText passed=true"))
    XCTAssertTrue(fullCheck.contains("equal=false suffixMatch=true"))

    let rejected = AIPolishDebugLog.replacePrecheck(
      source: "selection",
      original: "原文",
      current: nil,
      passed: false)
    XCTAssertTrue(rejected.contains("passed=false equal=false suffixMatch=false"))
    XCTAssertTrue(rejected.contains("current(len=-1)=<nil>"))

    let applied = AIPolishDebugLog.replaceApplied(
      source: "fullText",
      deleted: 12,
      inserted: 10,
      result: "润色结果")
    XCTAssertTrue(applied.contains("[replace-applied] source=fullText deleted=12 inserted=10"))
    XCTAssertTrue(applied.contains("result(len=4)=\"润色结果\""))

    let failure = AIPolishDebugLog.failure(stage: "request", message: "timeout")
    XCTAssertTrue(failure.contains("[failure] stage=request message=\"timeout\""))

    XCTAssertEqual(AIPolishDebugLog.join(["a", "b"]), "a\nb")
  }
  func testTextFieldTruncatesLongTextButKeepsLength() {
    let short = AIPolishDebugLog.textField("before", "第一句。")
    XCTAssertEqual(short, "before(len=4)=\"第一句。\"")

    let long = String(repeating: "长", count: 280)
    let field = AIPolishDebugLog.textField("captured", long)
    XCTAssertTrue(field.hasPrefix("captured(len=280,truncated="))
    XCTAssertTrue(field.contains("<truncated "))
    XCTAssertTrue(field.contains("chars>"))
  }

  func testCappedLinesRejectsEmptyAndNonPositiveLimits() {
    XCTAssertTrue(AIPolishDebugLog.cappedLines([]).isEmpty)
    for limit in [0, -1, Int.min] {
      XCTAssertTrue(AIPolishDebugLog.cappedLines(["header"], maxLines: limit).isEmpty)
      XCTAssertTrue(AIPolishDebugLog.cappedLines(["header"], maxCharacters: limit).isEmpty)
    }
  }

  func testCappedLinesSingleLineIncludesMarkerInCharacterBudget() {
    let marker = "…<log truncated>…"
    let line = "开头" + String(repeating: "中", count: 100) + "结尾"
    for limit in 1...marker.count {
      let result = AIPolishDebugLog.cappedLines([line], maxCharacters: limit)
      XCTAssertEqual(result, [String(line.prefix(limit))])
    }
    for limit in (marker.count + 1)...50 {
      let result = AIPolishDebugLog.cappedLines([line], maxCharacters: limit)
      XCTAssertEqual(result.count, 1)
      XCTAssertEqual(result.first?.count, limit)
      XCTAssertTrue(result.first?.contains(marker) == true)
    }
    let result = AIPolishDebugLog.cappedLines([line], maxCharacters: marker.count + 4)
    XCTAssertEqual(result, ["开头" + marker + "结尾"])
    XCTAssertEqual(AIPolishDebugLog.cappedLines([line], maxCharacters: line.count), [line])
  }

  func testCappedLinesCountsSeparatorsAndPreservesHeader() {
    let lines = ["头", "旧", "新"]
    XCTAssertEqual(AIPolishDebugLog.cappedLines(lines, maxLines: 1), ["头"])
    XCTAssertEqual(AIPolishDebugLog.cappedLines(lines, maxCharacters: 3), ["头", "新"])
    XCTAssertEqual(AIPolishDebugLog.cappedLines(lines, maxCharacters: 2), ["头"])
    let longHeader = String(repeating: "👨‍👩‍👧‍👦", count: 50)
    let capped = AIPolishDebugLog.cappedLines([longHeader, "新"], maxCharacters: 20)
    XCTAssertEqual(AIPolishDebugLog.join(capped).count, 20)
  }

  func testCappedLinesKeepsHeaderAndNewestWithinLimits() {
    let header = AIPolishDebugLog.header()
    var lines = [header]
    for i in 0..<200 { lines.append("line-\(i)-\(String(repeating: "x", count: 100))") }
    let capped = AIPolishDebugLog.cappedLines(lines, maxLines: 10, maxCharacters: 800)
    XCTAssertEqual(capped.first, header)
    XCTAssertLessThanOrEqual(capped.count, 10)
    XCTAssertLessThanOrEqual(capped.joined(separator: "\n").count, 800)
    XCTAssertTrue(capped.last?.contains("line-199") == true)
    XCTAssertFalse(capped.contains { $0.contains("line-0-") })

    // 默认上限下也不会无限增长。
    let defaultCapped = AIPolishDebugLog.cappedLines(lines)
    XCTAssertEqual(defaultCapped.first, header)
    XCTAssertLessThanOrEqual(defaultCapped.count, AIPolishDebugLog.maxLogLines)
    XCTAssertLessThanOrEqual(
      defaultCapped.joined(separator: "\n").count,
      AIPolishDebugLog.maxLogCharacters)
  }

}
