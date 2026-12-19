//
//  AIPolishDebugLog.swift
//  HamsterKit
//
//  AI 润色临时日志版（3.2.47/b57）：只负责把真机取文/恢复/请求/替换过程
//  格式化成可读文本行，供面板显示与复制发回。纯逻辑、只 import Foundation，
//  不含任何地址、不落盘、不外传；坐实宿主行为后下一版移除。
//

import Foundation

public enum AIPolishDebugLog {
  /// 临时日志版标识（坐实后下一版移除）。
  public static let temporaryVersion = "3.2.47/b57"

  /// 日志头：明确标注临时日志版。
  public static func header() -> String {
    "[AIPolish DEBUG LOG \(temporaryVersion)] 临时日志版：仅本地内存，坐实后下一版移除"
  }

  /// 文本字段：长度（Character 数）+ 全文（转义成单行，便于复制与阅读）。
  public static func quote(_ text: String?) -> String {
    guard let text else { return "<nil>" }
    return text.debugDescription
  }

  public static func textField(_ name: String, _ text: String?) -> String {
    let count = text?.count ?? -1
    return "\(name)(len=\(count))=\(quote(text))"
  }

  /// 点击入口：分流前看到的三份宿主快照 + 光标相关量。
  public static func entry(
    source: String,
    selectedText: String?,
    before: String?,
    after: String?,
    cursorNote: String
  ) -> String {
    "[entry] source=\(source) \(textField("selected", selectedText)) "
      + "\(textField("before", before)) \(textField("after", after)) "
      + "cursor(\(cursorNote))"
  }

  /// 分段取文初始快照：selected/before/after 长度+全文、光标相关量。
  public static func initialSnapshot(
    selectedText: String?,
    before: String,
    after: String,
    cursorNote: String
  ) -> String {
    "[capture-init] \(textField("selected", selectedText)) "
      + "\(textField("before", before)) \(textField("after", after)) "
      + "cursor(\(cursorNote))"
  }

  /// 左移真实位移规则诊断：与 AIPolishCaptureState.realDisplacement 同口径，
  /// 只读不改行为。明确标出 oldAfter 为空时 hasSuffix("") 恒真误算位移的硬伤是否触发。
  public static func leftDisplacementRule(
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    requestedLeftOffset: Int
  ) -> String {
    let limit = max(0, requestedLeftOffset)
    guard limit > 0 else { return "none(limit=0)" }

    if newAfter.hasSuffix(oldAfter) {
      let d = newAfter.count - oldAfter.count
      if d > 0, d <= limit {
        return "rule1-suffix-oldAfter(d=\(d) emptyOldAfterTrap=\(oldAfter.isEmpty))"
      }
    }
    if oldBefore.hasPrefix(newBefore) {
      let d = oldBefore.count - newBefore.count
      if d > 0, d <= limit {
        return "rule2-prefix-oldBefore(d=\(d))"
      }
    }
    let maxR = min(limit, oldBefore.count, newAfter.count)
    if maxR > 0 {
      for r in stride(from: maxR, through: 1, by: -1) {
        if oldBefore.suffix(r) == newAfter.prefix(r) {
          return "rule3-boundary-overlap(r=\(r))"
        }
      }
    }
    return "none"
  }

  /// 分段取文每一步：尝试序号、请求量、移动后快照、真实位移与命中规则、拼接结果、
  /// 判定与原因、状态机已推进步数。
  public static func captureStep(
    step: Int,
    stepsAdvanced: Int,
    requestedLeftOffset: Int,
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    realDisplacement: Int,
    totalMoved: Int,
    capturedText: String,
    outcome: String,
    decision: String,
    extra: Int,
    displacementRule: String
  ) -> String {
    "[capture-step attempt=\(step) steps=\(stepsAdvanced)] req=-\(requestedLeftOffset) "
      + "\(textField("oldBefore", oldBefore)) \(textField("oldAfter", oldAfter)) "
      + "\(textField("newBefore", newBefore)) \(textField("newAfter", newAfter)) "
      + "real=\(realDisplacement) rule=\(displacementRule) "
      + "totalMoved=\(totalMoved) extra=\(extra) "
      + "outcome=\(outcome) \(textField("captured", capturedText)) "
      + "decision=\(decision)"
  }

  /// 取文结束汇总（是否取全/截断、失败原因、初始 before 是否为空）。
  public static func captureFinish(
    capturedText: String,
    isComplete: Bool,
    isTruncated: Bool,
    totalMoved: Int,
    steps: Int,
    failure: String?,
    initialBeforeEmpty: Bool = false
  ) -> String {
    "[capture-finish] \(textField("captured", capturedText)) "
      + "isComplete=\(isComplete) isTruncated=\(isTruncated) "
      + "initialBeforeEmpty=\(initialBeforeEmpty) "
      + "totalMoved=\(totalMoved) steps=\(steps) failure=\(failure ?? "none")"
  }

  /// isComplete 判定与原因（把状态机的几个停止位摊开，真机一眼看出卡在哪）。
  /// emptyBeforeComplete=true 即「newBefore 为空 + totalMoved >= captured」提前判全的硬伤条件命中。
  public static func captureDecision(
    newBefore: String,
    totalMoved: Int,
    capturedCount: Int,
    isComplete: Bool,
    stoppedByStepLimit: Bool,
    stoppedByCharacterLimit: Bool,
    stoppedByStuck: Bool,
    stoppedByInconsistent: Bool
  ) -> String {
    let emptyBeforeComplete = isComplete && newBefore.isEmpty && totalMoved >= capturedCount
    let facts = "newBeforeEmpty=\(newBefore.isEmpty) totalMoved=\(totalMoved) "
      + "captured=\(capturedCount) emptyBeforeComplete=\(emptyBeforeComplete)"
    if isComplete {
      let reason = emptyBeforeComplete ? "newBeforeEmpty&&totalMoved>=captured" : "stateAlreadyComplete"
      return "complete(reason=\(reason) \(facts))"
    }
    if stoppedByStuck { return "stuck(\(facts))" }
    if stoppedByInconsistent { return "inconsistent(\(facts))" }
    if stoppedByStepLimit { return "step-limit(\(facts))" }
    if stoppedByCharacterLimit { return "character-limit(\(facts))" }
    return "continue(\(facts))"
  }

  /// 回移光标开始前快照。
  public static func restoreStart(
    moved: Int,
    currentBefore: String,
    currentAfter: String,
    originalBefore: String,
    originalAfter: String
  ) -> String {
    "[restore-start] moved=\(moved) \(textField("currentBefore", currentBefore)) "
      + "\(textField("currentAfter", currentAfter)) "
      + "\(textField("originalBefore", originalBefore)) "
      + "\(textField("originalAfter", originalAfter))"
  }

  /// 回移光标每一步：请求量、移动后快照、真实位移、已恢复/剩余。
  public static func restoreStep(
    step: Int,
    requestedRightOffset: Int,
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    realRightDisplacement: Int,
    restored: Int,
    remaining: Int,
    outcome: String
  ) -> String {
    "[restore-step step=\(step)] req=+\(requestedRightOffset) "
      + "\(textField("oldBefore", oldBefore)) \(textField("oldAfter", oldAfter)) "
      + "\(textField("newBefore", newBefore)) \(textField("newAfter", newAfter)) "
      + "real=\(realRightDisplacement) restored=\(restored) remaining=\(remaining) "
      + "outcome=\(outcome)"
  }

  /// 最终 before+after 双确认结果（当前快照 vs 取文前快照）。
  public static func restoreConfirmation(
    errorText: String?,
    currentBefore: String,
    currentAfter: String,
    originalBefore: String,
    originalAfter: String
  ) -> String {
    let beforeMatch = currentBefore == originalBefore
    let afterMatch = currentAfter == originalAfter
    return "[restore-confirm] result=\(errorText ?? "OK") "
      + "beforeMatch=\(beforeMatch) afterMatch=\(afterMatch) "
      + "\(textField("currentBefore", currentBefore)) "
      + "\(textField("currentAfter", currentAfter)) "
      + "\(textField("originalBefore", originalBefore)) "
      + "\(textField("originalAfter", originalAfter))"
  }

  /// 送出文本 / Workers 返回等带全文的文本事件。
  public static func textEvent(_ tag: String, text: String?) -> String {
    "[\(tag)] \(textField("text", text))"
  }

  /// 替换前校验：当前文本与原文对照（相等/后缀匹配/是否放行）。
  public static func replacePrecheck(
    source: String,
    original: String,
    current: String?,
    passed: Bool
  ) -> String {
    let currentText = current ?? ""
    let equal = current != nil && currentText == original
    let suffixMatch = current != nil && !currentText.isEmpty && original.hasSuffix(currentText)
    return "[replace-precheck] source=\(source) passed=\(passed) "
      + "equal=\(equal) suffixMatch=\(suffixMatch) "
      + "\(textField("original", original)) \(textField("current", current))"
  }

  /// 替换实际执行：删除/插入数量与结果全文。
  public static func replaceApplied(
    source: String,
    deleted: Int,
    inserted: Int,
    result: String
  ) -> String {
    "[replace-applied] source=\(source) deleted=\(deleted) inserted=\(inserted) "
      + "\(textField("result", result))"
  }

  /// 失败/异常记录。
  public static func failure(stage: String, message: String) -> String {
    "[failure] stage=\(stage) message=\(quote(message))"
  }

  /// 多行拼装成最终可复制文本。
  public static func join(_ lines: [String]) -> String {
    lines.joined(separator: "\n")
  }
}
