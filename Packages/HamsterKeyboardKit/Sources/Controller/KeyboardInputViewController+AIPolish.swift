//
//  KeyboardInputViewController+AIPolish.swift
//  HamsterKeyboardKit
//
//  AI 润色（3.2.43 最小闭环）+ 分段取文（3.2.44）+ 选中润色（3.2.45）+
//  光标双确认恢复与失败收尾（3.2.46）：门禁 → 有选区只润选区（不走
//  分段取文、不移动光标）/ 无选区向左分段取文 → 回移光标并 before+after
//  双确认 → 请求 → 结果面板 → 替换/取消/重新润色。未恢复或校验不过
//  一律放弃替换，不动正文。
//

import Foundation
import HamsterKit
import UIKit

struct AIPolishOrigin {
  let documentID: UUID
  let before: String
  let after: String
}

/// 键盘扩展内 AI 润色的运行状态（面板与请求在途状态放协调器，不放在视图里）。
final class AIPolishCoordinator {
  static let shared = AIPolishCoordinator()

  var isBusy = false
  var origin: AIPolishOrigin?
  /// 取消联网请求不释放光标；旧取文任务完成恢复清理后才允许下一轮取文。
  var cursorOwnerID: Int?
  var isCursorOperationActive: Bool {
    cursorOwnerID != nil
  }
  var originalText: String?
  var resultText: String?
  /// 本次润色来源：选区路径替换时绝不回退全文。
  var source: AIPolishSource = .fullText
  var task: Task<Void, Never>?
  weak var panel: AIPolishPanelView?

  /// 光标/选区变化版本号仅用于诊断，不能单独证明位移。
  var selectionChangeVersion = 0
  /// 请求代号：取消/重试/键盘消失后，旧任务晚到的回调不得覆盖新状态。
  var requestID = 0
  /// 3.2.50/b60 临时日志版：仅本次会话内存持有，不落盘、不外传；坐实后下一版移除。
  /// 日志数组由 AIPolishDebugLog.cappedLines 限长（保留头+最新行）。
  var debugLogLines: [String] = []

  var debugLogText: String {
    AIPolishDebugLog.join(debugLogLines)
  }

  func notifySelectionDidChange() {
    selectionChangeVersion &+= 1
  }

  func beginRequest() -> Int {
    requestID &+= 1
    return requestID
  }

  func invalidateRequest() {
    requestID &+= 1
  }

  func isCurrent(_ id: Int) -> Bool {
    isBusy && requestID == id
  }
}

extension KeyboardInputViewController {
  // MARK: - 门禁与取文

  /// 取文口径（3.2.45）：有非空选区用 selectedText，否则用 documentContextBeforeInput 可见段；
  /// 可见字符门禁对选区同样生效。
  func currentAIPolishCaptureText() -> String {
    AIPolishRules.gateText(
      selectedText: textDocumentProxy.selectedText,
      fullText: textDocumentProxy.documentContextBeforeInput)
  }

  func isAIPolishAvailableNow() -> Bool {
    AIPolishRules.isEnabled(
      hasFullAccess: hasFullAccess,
      workerURL: AIPolishStore.workerURL,
      text: currentAIPolishCaptureText(),
      isBusy: AIPolishCoordinator.shared.isBusy
        || AIPolishCoordinator.shared.isCursorOperationActive)
  }

  /// 刷新所有 AI 键样式（可用状态随完全访问/地址/文本/空闲变化）。
  func refreshAIPolishButtons() {
    keyboardContext.hasFullAccess = hasFullAccess
    func walk(_ view: UIView) {
      if let button = view as? KeyboardButton {
        if button.item.action == .aiPolish { button.refreshButtonStyle() }
        return
      }
      view.subviews.forEach(walk)
    }
    walk(view)
  }

  // MARK: - 临时日志（3.2.49/b59，坐实后下一版移除）

  private func resetAIPolishDebugLog() {
    let coordinator = AIPolishCoordinator.shared
    coordinator.debugLogLines = [AIPolishDebugLog.header()]
    coordinator.panel?.setDebugLog(coordinator.debugLogText)
  }

  private func appendAIPolishDebugLog(_ line: String, requestID: Int? = nil) {
    let coordinator = AIPolishCoordinator.shared
    if let requestID, requestID != coordinator.requestID { return }
    coordinator.debugLogLines.append(line)
    coordinator.debugLogLines = AIPolishDebugLog.cappedLines(coordinator.debugLogLines)
    if !coordinator.isBusy {
      coordinator.panel?.setDebugLog(coordinator.debugLogText)
    }
  }

  private func aiPolishCursorNote(
    proxy: UITextDocumentProxy,
    selectedText: String?,
    before: String?,
    after: String?
  ) -> String {
    let beforeCount = before?.count ?? -1
    let afterCount = after?.count ?? -1
    let selectedCount = selectedText?.count ?? -1
    return "beforeLen=\(beforeCount) afterLen=\(afterCount) "
      + "selectedLen=\(selectedCount) selectedIsNil=\(selectedText == nil) "
      + "contextTotal=\(max(0, beforeCount) + max(0, afterCount))"
  }

  // MARK: - 点击入口

  /// AI 键释放动作。不可用时直接忽略：不弹错、不出网（灰色双层拦截）。
  func handleAIPolishTap() {
    guard isAIPolishAvailableNow() else { return }
    let coordinator = AIPolishCoordinator.shared
    guard !coordinator.isBusy, !coordinator.isCursorOperationActive else { return }
    guard let url = AIPolishStore.workerURL else { return }

    resetAIPolishDebugLog()
    let proxy = textDocumentProxy
    let selected = proxy.selectedText
    let before = proxy.documentContextBeforeInput
    let after = proxy.documentContextAfterInput
    coordinator.origin = AIPolishOrigin(
      documentID: proxy.documentIdentifier,
      before: before ?? "",
      after: after ?? "")
    let source = AIPolishRules.chooseSource(selectedText: selected)
    appendAIPolishDebugLog(AIPolishDebugLog.entry(
      source: source == .selection ? "selection" : "fullText",
      selectedText: selected,
      before: before,
      after: after,
      cursorNote: aiPolishCursorNote(
        proxy: proxy,
        selectedText: selected,
        before: before,
        after: after)))
    switch source {
    case .selection:
      guard let selected, !selected.isEmpty else { return }
      // 已知超限时优先报告长度错误，不截断、不出网。
      guard AIPolishRules.isSelectionWithinLimit(selected) else {
        coordinator.originalText = nil
        coordinator.resultText = nil
        coordinator.source = .fullText
        let message = AIPolishRules.message(for: AIPolishError.selectionTooLong)
        appendAIPolishDebugLog(AIPolishDebugLog.failure(
          stage: "gate",
          message: message))
        presentAIPolishPanel()
        coordinator.panel?.showError(message)
        refreshAIPolishButtons()
        return
      }
      // 宿主可能把选区截断成首尾句双空格拼接，绝不静默送残文。
      guard !AIPolishRules.isSelectionLikelyTruncated(selected) else {
        coordinator.originalText = nil
        coordinator.resultText = nil
        coordinator.source = .fullText
        appendAIPolishDebugLog(AIPolishDebugLog.failure(
          stage: "gate",
          message: "selectionLikelyTruncated"))
        presentAIPolishPanel()
        coordinator.panel?.showError(AIPolishRules.selectionTruncatedMessage)
        refreshAIPolishButtons()
        return
      }
      startAIPolishRequest(text: selected, workerURL: url, source: .selection)
    case .fullText:
      startAIPolishFullTextRequest(workerURL: url)
    }
  }

  /// 选区、全文和重试共用的最终发送门禁。
  @MainActor
  private func validateAIPolishSend(
    text: String,
    workerURL: URL,
    requestID: Int
  ) throws {
    let coordinator = AIPolishCoordinator.shared
    guard !Task.isCancelled, coordinator.isCurrent(requestID) else {
      throw AIPolishError.cancelled
    }
    guard hasFullAccess else { throw AIPolishError.fullAccessRequired }
    guard AIPolishStore.workerURL == workerURL else {
      throw AIPolishError.invalidAddress
    }
    guard let origin = coordinator.origin,
          textDocumentProxy.documentIdentifier == origin.documentID
    else { throw AIPolishError.cancelled }
    try AIPolishRules.validateRequestText(text)
  }

  /// 全文路径（3.2.44）：无选区时先分段取文、回移光标并双确认，再请求。
  private func startAIPolishFullTextRequest(workerURL: URL) {
    let coordinator = AIPolishCoordinator.shared
    guard let origin = coordinator.origin else { return }
    coordinator.task?.cancel()
    let requestID = coordinator.beginRequest()
    coordinator.isBusy = true
    coordinator.source = .fullText
    coordinator.originalText = nil
    coordinator.resultText = nil
    presentAIPolishPanel()
    coordinator.panel?.showLoading()
    refreshAIPolishButtons()

    coordinator.task = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let text = try await self.captureAIPolishText(
          requestID: requestID,
          documentID: origin.documentID)
        guard coordinator.isCurrent(requestID), !Task.isCancelled else { return }
        guard text.count <= AIPolishCaptureState.maxCharacters else {
          throw AIPolishTextCaptureError.incomplete
        }
        try self.validateAIPolishSend(text: text, workerURL: workerURL, requestID: requestID)
        coordinator.originalText = text
        self.appendAIPolishDebugLog(
          AIPolishDebugLog.textEvent("sent", text: text), requestID: requestID)
        let result = try await AIPolishClient.polish(text: text, workerURL: workerURL)
        self.finishAIPolishSuccess(result, requestID: requestID)
      } catch {
        self.finishAIPolishFailure(error, requestID: requestID)
      }
    }
  }

  // MARK: - 分段取文（3.2.44）与光标恢复（3.2.46）

  /// 取消后仍允许原任务在同一文档中完成有限恢复，不允许操作新文档或选区。
  @MainActor
  private func ownsAIPolishCursor(requestID: Int, documentID: UUID) -> Bool {
    let proxy = textDocumentProxy
    return AIPolishCoordinator.shared.cursorOwnerID == requestID
      && proxy.documentIdentifier == documentID
      && (proxy.selectedText?.isEmpty ?? true)
  }

  /// 无选区时向左分段取文：每步 adjustTextPosition(-N) 后等
  /// 宿主快照变化，按真实位移拼接；结束时无论成败
  /// 都先回移光标并做 before+after 双确认。取不全或恢复失败均抛错，
  /// 绝不拿残缺文本或错位光标去润色/替换。
  @MainActor
  func captureAIPolishText(requestID: Int, documentID: UUID) async throws -> String {
    let coordinator = AIPolishCoordinator.shared
    guard !Task.isCancelled, coordinator.cursorOwnerID == nil,
          coordinator.isCurrent(requestID)
    else { throw AIPolishError.cancelled }
    let proxy = textDocumentProxy
    guard proxy.documentIdentifier == documentID,
          proxy.selectedText?.isEmpty ?? true
    else { throw AIPolishTextCaptureError.inconsistent }
    coordinator.cursorOwnerID = requestID
    defer {
      if coordinator.cursorOwnerID == requestID {
        coordinator.cursorOwnerID = nil
        refreshAIPolishButtons()
      }
    }
    func log(_ line: String) {
      self.appendAIPolishDebugLog(line, requestID: requestID)
    }
    let initialBefore = proxy.documentContextBeforeInput ?? ""
    let initialAfter = proxy.documentContextAfterInput ?? ""
    let initialSelected = proxy.selectedText
    log(AIPolishDebugLog.initialSnapshot(
      selectedText: initialSelected,
      before: initialBefore,
      after: initialAfter,
      cursorNote: aiPolishCursorNote(
        proxy: proxy,
        selectedText: initialSelected,
        before: initialBefore,
        after: initialAfter)))
    var state = AIPolishCaptureState(before: initialBefore, after: initialAfter)
    let totalDeadline = Date().addingTimeInterval(AIPolishCaptureState.totalTimeout)
    var failure: Error?

    while state.shouldContinue {
      if Task.isCancelled || !coordinator.isCurrent(requestID) {
        failure = AIPolishTextCaptureError.cancelled
        log(AIPolishDebugLog.failure(stage: "capture", message: "cancelled"))
        break
      }
      if Date() >= totalDeadline {
        failure = AIPolishTextCaptureError.timeout
        log(AIPolishDebugLog.failure(stage: "capture", message: "total-timeout"))
        break
      }
      let version = coordinator.selectionChangeVersion
      let oldBefore = state.lastBefore
      let oldAfter = state.lastAfter
      // 3.2.49/b59 按句取文：句内只左移到句首（不超过 before 长度）；
      // 到句首后只左移 1 格跨入上一句，绝不一次跨过多句漏取。
      let requested: Int
      if oldBefore.isEmpty {
        requested = 1
      } else {
        requested = min(AIPolishCaptureState.stepOffset, max(1, oldBefore.count))
      }

      guard ownsAIPolishCursor(requestID: requestID, documentID: documentID) else {
        throw AIPolishTextCaptureError.inconsistent
      }
      proxy.adjustTextPosition(byCharacterOffset: -requested)
      // 已发出的移动必须先结算，取消只阻止下一步移动和联网。
      let changed = await waitForAIPolishSelectionChange(
        since: version,
        oldBefore: oldBefore,
        oldAfter: oldAfter,
        stepTimeout: AIPolishCaptureState.stepTimeout,
        totalDeadline: totalDeadline,
        ignoreCancellation: true,
        requestID: requestID,
        documentID: documentID)
      guard ownsAIPolishCursor(requestID: requestID, documentID: documentID) else {
        throw AIPolishTextCaptureError.inconsistent
      }
      if !changed {
        if Task.isCancelled || !coordinator.isCurrent(requestID) {
          failure = AIPolishTextCaptureError.cancelled
          log(AIPolishDebugLog.failure(stage: "capture", message: "wait-cancelled"))
          break
        }
        if !oldBefore.isEmpty || Date() >= totalDeadline {
          failure = AIPolishTextCaptureError.timeout
          log(AIPolishDebugLog.failure(stage: "capture", message: "wait-timeout"))
          break
        }
        // 句首再左移无变化（单步等待超时且总超时未到）：确认到文首；
        // 落到下面 applyStep 的 reachedStart。
      }

      let newBefore = proxy.documentContextBeforeInput ?? ""
      let newAfter = proxy.documentContextAfterInput ?? ""
      let displacementRule = AIPolishDebugLog.leftDisplacementRule(
        oldBefore: oldBefore,
        oldAfter: oldAfter,
        newBefore: newBefore,
        newAfter: newAfter,
        requestedLeftOffset: requested)
      let oldCapturedCount = state.capturedText.count
      let oldSteps = state.steps
      let outcome = state.applyStep(
        newBefore: newBefore,
        newAfter: newAfter,
        requestedLeftOffset: requested)
      let outcomeName: String
      let realDisplacement: Int
      switch outcome {
      case .advanced(let real):
        outcomeName = "advanced"
        realDisplacement = real
      case .reachedStart:
        outcomeName = "reachedStart"
        realDisplacement = 0
      case .noMovement:
        outcomeName = "noMovement"
        realDisplacement = 0
      case .inconsistent:
        outcomeName = "inconsistent"
        realDisplacement = 0
      }
      log(AIPolishDebugLog.captureStep(
        step: oldSteps + 1,
        stepsAdvanced: state.steps,
        requestedLeftOffset: requested,
        oldBefore: oldBefore,
        oldAfter: oldAfter,
        newBefore: newBefore,
        newAfter: newAfter,
        realDisplacement: realDisplacement,
        totalMoved: state.totalMoved,
        capturedText: state.capturedText,
        outcome: outcomeName,
        decision: AIPolishDebugLog.captureDecision(
          newBefore: newBefore,
          totalMoved: state.totalMoved,
          capturedCount: state.capturedText.count,
          isComplete: state.isComplete,
          stoppedByStepLimit: state.stoppedByStepLimit,
          stoppedByCharacterLimit: state.stoppedByCharacterLimit,
          stoppedByStuck: state.stoppedByStuck,
          stoppedByInconsistent: state.stoppedByInconsistent,
          reachedStart: state.reachedStart),
        extra: state.totalMoved - oldCapturedCount,
        displacementRule: displacementRule))
      if Task.isCancelled || !coordinator.isCurrent(requestID) {
        failure = AIPolishTextCaptureError.cancelled
        log(AIPolishDebugLog.failure(stage: "capture", message: "cancelled-after-step"))
        break
      }
      switch outcome {
      case .advanced, .reachedStart:
        break
      case .noMovement, .inconsistent:
        failure = AIPolishTextCaptureError.captureIncomplete
      }
      if failure != nil { break }
    }

    // 3.2.50/b60：完整性只看 reachedStart + 逐句拼接一致（state.isComplete），
    // 不再拿 moved/capturedLen 数字是否相等做条件；真取不全才报 captureIncomplete。
    if failure == nil, !state.isComplete {
      failure = AIPolishTextCaptureError.captureIncomplete
    }

    let ambiguousTarget = AIPolishCursorRestoreState.hasAmbiguousTarget(
      capturedText: state.capturedText,
      originalBefore: initialBefore,
      originalAfter: initialAfter)
    let measuredMoved = state.measuredMovedBeforeReconcile.map { String($0) } ?? "nil"

    log(AIPolishDebugLog.captureFinish(
      capturedText: state.capturedText,
      isComplete: state.isComplete,
      isTruncated: state.isTruncated,
      reachedStart: state.reachedStart,
      totalMoved: state.totalMoved,
      steps: state.steps,
      failure: failure.map { String(describing: $0) },
      initialBeforeEmpty: initialBefore.isEmpty)
      + " measuredMovedBeforeReconcile=\(measuredMoved)"
      + " reconciledMoved=\(state.totalMoved)"
      + " capturedLen=\(state.capturedText.count)"
      + " requiresDistanceConfirmation=\(ambiguousTarget)")

    // 3.2.46: 完整回移：小步 + 每步确认真实位移 + 最终 before/after 双确认。
    let restoreError = await restoreAIPolishCursorRight(
      by: state.totalMoved,
      originalBefore: initialBefore,
      originalAfter: initialAfter,
      requiresDistanceConfirmation: ambiguousTarget,
      requestID: requestID,
      documentID: documentID)
    guard ownsAIPolishCursor(requestID: requestID, documentID: documentID) else {
      throw AIPolishTextCaptureError.inconsistent
    }
    guard !Task.isCancelled, coordinator.isCurrent(requestID) else {
      throw AIPolishError.cancelled
    }
    if let restoreError {
      throw restoreError
    }

    if let failure { throw failure }
    return state.capturedText
  }

  /// 只以快照变化确认移动；selectionDidChange 回调可能先于快照更新。
  /// 单步超时 + 总超时都设限，避免异步宿主卡死。恢复光标时即使任务被
  /// 取消也要尝试走完（ignoreCancellation = true），避免把光标留在左边。
  @MainActor
  func waitForAIPolishSelectionChange(
    since version: Int,
    oldBefore: String,
    oldAfter: String,
    stepTimeout: TimeInterval,
    totalDeadline: Date,
    ignoreCancellation: Bool = false,
    requestID: Int,
    documentID: UUID
  ) async -> Bool {
    let stepDeadline = Date().addingTimeInterval(stepTimeout)
    while Date() < stepDeadline, Date() < totalDeadline {
      if !ignoreCancellation, Task.isCancelled { return false }
      guard ownsAIPolishCursor(requestID: requestID, documentID: documentID) else { return false }
      let proxy = textDocumentProxy
      let before = proxy.documentContextBeforeInput ?? ""
      let after = proxy.documentContextAfterInput ?? ""
      if before != oldBefore || after != oldAfter { return true }
      if ignoreCancellation {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            continuation.resume()
          }
        }
      } else {
        try? await Task.sleep(nanoseconds: 20_000_000)
      }
    }
    // 最后一次轮询睡眠可能跨过截止时间，仍结算已发生的位移。
    guard ignoreCancellation || !Task.isCancelled,
          ownsAIPolishCursor(requestID: requestID, documentID: documentID)
    else { return false }
    return (textDocumentProxy.documentContextBeforeInput ?? "") != oldBefore
      || (textDocumentProxy.documentContextAfterInput ?? "") != oldAfter
  }

  /// 小步回移光标：每步等回调/轮询确认真实位移，最终与取文前记录的
  /// before+after 双确认。返回 nil 表示已恢复；否则返回具体错误，调用方
  /// 必须放弃后续替换、不动正文。
  @MainActor
  func restoreAIPolishCursorRight(
    by moved: Int,
    originalBefore: String,
    originalAfter: String,
    requiresDistanceConfirmation: Bool = false,
    requestID: Int,
    documentID: UUID
  ) async -> AIPolishCursorRestoreError? {
    func ownsCursor() -> Bool {
      self.ownsAIPolishCursor(requestID: requestID, documentID: documentID)
    }
    func log(_ line: String) {
      self.appendAIPolishDebugLog(line, requestID: requestID)
    }
    guard ownsCursor() else { return .notRestored }
    let proxy = textDocumentProxy
    let currentBefore = proxy.documentContextBeforeInput ?? ""
    let currentAfter = proxy.documentContextAfterInput ?? ""
    var state = AIPolishCursorRestoreState(
      originalBefore: originalBefore,
      originalAfter: originalAfter,
      moved: moved,
      currentBefore: currentBefore,
      currentAfter: currentAfter,
      requiresDistanceConfirmation: requiresDistanceConfirmation)
    log(AIPolishDebugLog.restoreStart(
      moved: moved,
      currentBefore: currentBefore,
      currentAfter: currentAfter,
      originalBefore: originalBefore,
      originalAfter: originalAfter))
    if moved <= 0 {
      let error = state.confirmationError(currentBefore: currentBefore, currentAfter: currentAfter)
      log(AIPolishDebugLog.restoreConfirmation(
        errorText: error.map { String(describing: $0) },
        currentBefore: currentBefore,
        currentAfter: currentAfter,
        originalBefore: originalBefore,
        originalAfter: originalAfter))
      return error
    }

    let totalDeadline = Date().addingTimeInterval(AIPolishCaptureState.totalTimeout)
    while state.shouldContinue {
      guard ownsCursor() else { return .notRestored }
      if Date() >= totalDeadline {
        log(AIPolishDebugLog.failure(stage: "restore", message: "timeout"))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining,
          requestID: requestID,
          documentID: documentID)
        guard ownsCursor() else { return .notRestored }
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        log(AIPolishDebugLog.restoreConfirmation(
          errorText: String(describing: AIPolishCursorRestoreError.timeout),
          currentBefore: nowBefore,
          currentAfter: nowAfter,
          originalBefore: originalBefore,
          originalAfter: originalAfter))
        return .timeout
      }
      let coordinator = AIPolishCoordinator.shared
      let version = coordinator.selectionChangeVersion
      let oldBefore = state.lastBefore
      let oldAfter = state.lastAfter
      let requested = state.nextRequestedOffset

      guard ownsCursor() else { return .notRestored }
      proxy.adjustTextPosition(byCharacterOffset: requested)
      let changed = await waitForAIPolishSelectionChange(
        since: version,
        oldBefore: oldBefore,
        oldAfter: oldAfter,
        stepTimeout: AIPolishCaptureState.stepTimeout,
        totalDeadline: totalDeadline,
        ignoreCancellation: true,
        requestID: requestID,
        documentID: documentID)
      guard ownsCursor() else { return .notRestored }
      if !changed {
        log(AIPolishDebugLog.failure(stage: "restore", message: "stuck-wait"))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining,
          requestID: requestID,
          documentID: documentID)
        guard ownsCursor() else { return .notRestored }
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        log(AIPolishDebugLog.restoreConfirmation(
          errorText: String(describing: AIPolishCursorRestoreError.stuck),
          currentBefore: nowBefore,
          currentAfter: nowAfter,
          originalBefore: originalBefore,
          originalAfter: originalAfter))
        return .stuck
      }

      let newBefore = proxy.documentContextBeforeInput ?? ""
      let newAfter = proxy.documentContextAfterInput ?? ""
      let outcome = state.applyStep(
        newBefore: newBefore,
        newAfter: newAfter,
        requestedRightOffset: requested)
      let confirmedNow = state.isAtOriginal(before: newBefore, after: newAfter)
      let outcomeName: String
      let realRightDisplacement: Int
      switch outcome {
      case .advanced(let real):
        outcomeName = "advanced"
        realRightDisplacement = real
      case .noMovement:
        outcomeName = confirmedNow ? "confirmed" : "noMovement"
        realRightDisplacement = 0
      case .inconsistent:
        outcomeName = confirmedNow ? "confirmed" : "inconsistent"
        realRightDisplacement = 0
      }
      log(AIPolishDebugLog.restoreStep(
        step: state.steps,
        requestedRightOffset: requested,
        oldBefore: oldBefore,
        oldAfter: oldAfter,
        newBefore: newBefore,
        newAfter: newAfter,
        realRightDisplacement: realRightDisplacement,
        restored: state.restored,
        remaining: state.remaining,
        outcome: outcomeName,
        moved: state.totalToRestore))
      // 重复句可能产生相同快照，最终还需核对已恢复的位移。
      if confirmedNow { break }
      switch outcome {
      case .advanced:
        break
      case .noMovement:
        let error = state.failure ?? .stuck
        log(AIPolishDebugLog.failure(
          stage: "restore",
          message: String(describing: error)))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining,
          requestID: requestID,
          documentID: documentID)
        guard ownsCursor() else { return .notRestored }
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        log(AIPolishDebugLog.restoreConfirmation(
          errorText: String(describing: error),
          currentBefore: nowBefore,
          currentAfter: nowAfter,
          originalBefore: originalBefore,
          originalAfter: originalAfter))
        return error
      case .inconsistent:
        let error = state.failure ?? .inconsistent
        log(AIPolishDebugLog.failure(
          stage: "restore",
          message: String(describing: error)))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining,
          requestID: requestID,
          documentID: documentID)
        guard ownsCursor() else { return .notRestored }
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        log(AIPolishDebugLog.restoreConfirmation(
          errorText: String(describing: error),
          currentBefore: nowBefore,
          currentAfter: nowAfter,
          originalBefore: originalBefore,
          originalAfter: originalAfter))
        return error
      }
    }

    guard ownsCursor() else { return .notRestored }
    let finalBefore = proxy.documentContextBeforeInput ?? ""
    let finalAfter = proxy.documentContextAfterInput ?? ""
    let confirmationError = state.confirmationError(
      currentBefore: finalBefore,
      currentAfter: finalAfter)
    // 距离要求由状态机统一判断；已经记录的恢复失败不能被最终快照覆盖。
    let error = state.failure ?? confirmationError
    log(AIPolishDebugLog.restoreConfirmation(
      errorText: error.map { String(describing: $0) },
      currentBefore: finalBefore,
      currentAfter: finalAfter,
      originalBefore: originalBefore,
      originalAfter: originalAfter))
    return error
  }

  /// 回移失败时的尽力补救：按快照差/剩余量再尝试把光标送回原位，
  /// 最多几次、限时 1.5 秒；失败也不覆盖原始错误，只保证尽量不留半路。
  @MainActor
  private func bestEffortRestoreAIPolishCursor(
    originalBefore: String,
    originalAfter: String,
    remainingHint: Int,
    requestID: Int,
    documentID: UUID
  ) async {
    guard ownsAIPolishCursor(requestID: requestID, documentID: documentID) else { return }
    let proxy = textDocumentProxy
    func confirmed(_ before: String, _ after: String) -> Bool {
      AIPolishCursorRestoreState.matchesOriginal(
        before: before,
        after: after,
        originalBefore: originalBefore,
        originalAfter: originalAfter)
    }
    var before = proxy.documentContextBeforeInput ?? ""
    var after = proxy.documentContextAfterInput ?? ""
    if confirmed(before, after) { return }
    let deadline = Date().addingTimeInterval(1.5)
    var hint = max(0, remainingHint)
    for _ in 0..<4 {
      if Date() >= deadline { break }
      let estimated = Self.recoveryRightOffset(
        before: before,
        after: after,
        originalBefore: originalBefore,
        originalAfter: originalAfter,
        remainingHint: hint)
      guard estimated > 0 else { break }
      let offset = after.isEmpty
        ? 1
        : min(estimated, AIPolishCursorRestoreState.stepOffset, after.count)
      guard offset > 0 else { break }
      let coordinator = AIPolishCoordinator.shared
      let version = coordinator.selectionChangeVersion
      guard ownsAIPolishCursor(requestID: requestID, documentID: documentID) else { return }
      proxy.adjustTextPosition(byCharacterOffset: offset)
      _ = await waitForAIPolishSelectionChange(
        since: version,
        oldBefore: before,
        oldAfter: after,
        stepTimeout: 0.4,
        totalDeadline: deadline,
        ignoreCancellation: true,
        requestID: requestID,
        documentID: documentID)
      guard ownsAIPolishCursor(requestID: requestID, documentID: documentID) else { return }
      let newBefore = proxy.documentContextBeforeInput ?? ""
      let newAfter = proxy.documentContextAfterInput ?? ""
      if newBefore == before, newAfter == after { break }
      // 3.2.50/b60 自查：补救步也只扣实测右移量，不拿请求量充位移。
      let actual = AIPolishCursorRestoreState.realRightDisplacement(
        oldBefore: before,
        oldAfter: after,
        newBefore: newBefore,
        newAfter: newAfter,
        requestedRightOffset: offset)
      before = newBefore
      after = newAfter
      if confirmed(before, after) { break }
      guard actual > 0 else {
        appendAIPolishDebugLog(
          AIPolishDebugLog.failure(stage: "restore-recovery", message: "unverified-displacement"),
          requestID: requestID)
        break
      }
      if hint > 0 { hint = max(0, hint - actual) }
    }
  }

  /// 估算回原位还需右移的格数：同句可用 after 后缀差；句末 after 空且 before 是
  /// originalBefore 前缀时补足差值；否则退回剩余量 hint。
  private static func recoveryRightOffset(
    before: String,
    after: String,
    originalBefore: String,
    originalAfter: String,
    remainingHint: Int
  ) -> Int {
    if !originalAfter.isEmpty, after.hasSuffix(originalAfter) {
      let d = after.count - originalAfter.count
      if d > 0 { return remainingHint > 0 ? min(d, remainingHint) : d }
    }
    if originalAfter.isEmpty, after.isEmpty,
       !originalBefore.isEmpty, originalBefore.hasPrefix(before) {
      let d = originalBefore.count - before.count
      if d > 0 { return remainingHint > 0 ? min(d, remainingHint) : d }
    }
    if remainingHint > 0 { return remainingHint }
    return 0
  }

  // MARK: - 面板与请求

  private var aiPolishRootView: KeyboardRootView? {
    view.subviews.first { $0 is KeyboardRootView } as? KeyboardRootView
  }

  private func presentAIPolishPanel() {
    guard let root = aiPolishRootView else { return }
    let coordinator = AIPolishCoordinator.shared
    let panel = coordinator.panel ?? AIPolishPanelView()
    panel.onCancel = { [weak self] in self?.cancelAIPolish() }
    panel.onRetry = { [weak self] in self?.retryAIPolish() }
    panel.onReplace = { [weak self] in self?.replaceWithAIPolishResult() }
    coordinator.panel = panel
    panel.setDebugLog(coordinator.debugLogText)
    root.showAIPolishPanel(panel)
  }

  private func dismissAIPolishPanel() {
    let coordinator = AIPolishCoordinator.shared
    coordinator.panel?.setDebugLog("")
    coordinator.panel?.removeFromSuperview()
    coordinator.panel = nil
    coordinator.debugLogLines.removeAll(keepingCapacity: false)
    aiPolishRootView?.hideAIPolishPanel()
  }

  /// 直接请求原文（选区路径与重新润色共用）；选区路径不调分段取文、不移动光标。
  private func startAIPolishRequest(text: String, workerURL: URL, source: AIPolishSource) {
    let coordinator = AIPolishCoordinator.shared
    coordinator.task?.cancel()
    let requestID = coordinator.beginRequest()
    coordinator.isBusy = true
    coordinator.source = source
    coordinator.originalText = text
    coordinator.resultText = nil
    presentAIPolishPanel()
    coordinator.panel?.showLoading()
    refreshAIPolishButtons()

    coordinator.task = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        try self.validateAIPolishSend(text: text, workerURL: workerURL, requestID: requestID)
        self.appendAIPolishDebugLog(
          AIPolishDebugLog.textEvent("sent", text: text), requestID: requestID)
        let result = try await AIPolishClient.polish(text: text, workerURL: workerURL)
        self.finishAIPolishSuccess(result, requestID: requestID)
      } catch {
        self.finishAIPolishFailure(error, requestID: requestID)
      }
    }
  }

  private func finishAIPolishSuccess(_ result: String, requestID: Int) {
    let coordinator = AIPolishCoordinator.shared
    guard coordinator.isCurrent(requestID) else { return }
    appendAIPolishDebugLog(
      AIPolishDebugLog.textEvent("worker-result", text: result), requestID: requestID)
    coordinator.isBusy = false
    coordinator.task = nil
    coordinator.resultText = result
    coordinator.panel?.setDebugLog(coordinator.debugLogText)
    coordinator.panel?.showResult(result)
    refreshAIPolishButtons()
  }

  private func finishAIPolishFailure(_ error: Error, requestID: Int) {
    let coordinator = AIPolishCoordinator.shared
    guard coordinator.isCurrent(requestID) else { return }
    if error is CancellationError {
      cancelAIPolish()
      return
    }
    appendAIPolishDebugLog(AIPolishDebugLog.failure(
      stage: "request",
      message: String(describing: error)), requestID: requestID)
    coordinator.isBusy = false
    coordinator.task = nil
    coordinator.panel?.setDebugLog(coordinator.debugLogText)
    if let aiError = error as? AIPolishError, aiError == .cancelled {
      cancelAIPolish()
      return
    }
    if let restoreError = error as? AIPolishCursorRestoreError {
      coordinator.panel?.showError(restoreError.message)
      refreshAIPolishButtons()
      return
    }
    if let captureError = error as? AIPolishTextCaptureError {
      if captureError == .cancelled {
        cancelAIPolish()
        return
      }
      coordinator.panel?.showError(captureError.message)
      refreshAIPolishButtons()
      return
    }
    coordinator.panel?.showError(AIPolishRules.message(for: error))
    refreshAIPolishButtons()
  }

  // MARK: - 面板按钮

  /// 取消：关闭面板、取消在途请求、不改正文（若取文任务仍在恢复光标，
  /// 任务会继续尝试回移并双确认，旧请求代号保证其回调不覆盖新状态）。
  func cancelAIPolish() {
    let coordinator = AIPolishCoordinator.shared
    coordinator.task?.cancel()
    coordinator.task = nil
    coordinator.invalidateRequest()
    coordinator.isBusy = false
    coordinator.originalText = nil
    coordinator.resultText = nil
    coordinator.origin = nil
    coordinator.source = .fullText
    dismissAIPolishPanel()
    refreshAIPolishButtons()
  }

  /// 键盘消失/切换时的收尾：有面板或在途请求就取消并清理。
  func finishAIPolishOnDisappear() {
    let coordinator = AIPolishCoordinator.shared
    if coordinator.isBusy || coordinator.panel != nil {
      cancelAIPolish()
    }
  }

  /// 重新润色：重发同一份捕获原文（选区路径重发同一选区原文），不重新取文。
  func retryAIPolish() {
    let coordinator = AIPolishCoordinator.shared
    guard !coordinator.isBusy, !coordinator.isCursorOperationActive,
          let original = coordinator.originalText else { return }
    guard let url = AIPolishStore.workerURL else {
      coordinator.panel?.showError(AIPolishRules.message(for: AIPolishError.invalidAddress))
      return
    }
    if coordinator.source == .selection,
       !AIPolishRules.isSelectionWithinLimit(original) {
      coordinator.panel?.showError(AIPolishRules.message(for: AIPolishError.selectionTooLong))
      return
    }
    resetAIPolishDebugLog()
    appendAIPolishDebugLog(AIPolishDebugLog.textEvent("retry", text: original))
    startAIPolishRequest(text: original, workerURL: url, source: coordinator.source)
  }

  /// 选区替换不移动光标；全文替换必须重新捕获并校验完整原文。
  func replaceWithAIPolishResult() {
    let coordinator = AIPolishCoordinator.shared
    guard !coordinator.isBusy, !coordinator.isCursorOperationActive,
          let original = coordinator.originalText,
          let result = coordinator.resultText
    else { return }
    let proxy = textDocumentProxy

    switch coordinator.source {
    case .selection:
      guard let origin = coordinator.origin,
            proxy.documentIdentifier == origin.documentID
      else {
        coordinator.panel?.showError(AIPolishRules.textChangedMessage)
        return
      }
      let currentSelection = proxy.selectedText
      let passed = AIPolishRules.canReplaceSelection(
        original: original,
        currentSelection: currentSelection)
      appendAIPolishDebugLog(AIPolishDebugLog.replacePrecheck(
        source: "selection",
        original: original,
        current: currentSelection,
        passed: passed))
      guard passed, proxy.documentIdentifier == origin.documentID,
            AIPolishRules.canReplaceSelection(original: original, currentSelection: proxy.selectedText)
      else {
        coordinator.panel?.showError(AIPolishRules.textChangedMessage)
        return
      }
      proxy.insertText(result)
      appendAIPolishDebugLog(AIPolishDebugLog.replaceApplied(
        source: "selection",
        deleted: original.count,
        inserted: result.count,
        result: result))
    case .fullText:
      verifyAndReplaceAIPolishFullText(original: original, result: result)
      return
    }

    finishAIPolishReplacement()
  }

  private func finishAIPolishReplacement() {
    let coordinator = AIPolishCoordinator.shared
    coordinator.isBusy = false
    coordinator.task = nil
    coordinator.originalText = nil
    coordinator.resultText = nil
    coordinator.origin = nil
    coordinator.source = .fullText
    dismissAIPolishPanel()
    refreshAIPolishButtons()
  }

  @MainActor
  private func verifyAndReplaceAIPolishFullText(original: String, result: String) {
    let coordinator = AIPolishCoordinator.shared
    let proxy = textDocumentProxy
    guard !coordinator.isBusy, !coordinator.isCursorOperationActive,
          let origin = coordinator.origin,
          proxy.documentIdentifier == origin.documentID,
          proxy.selectedText?.isEmpty ?? true,
          (proxy.documentContextAfterInput ?? "") == origin.after
    else {
      coordinator.panel?.showError(AIPolishRules.textChangedMessage)
      return
    }
    let visibleBefore = proxy.documentContextBeforeInput
    let precheck = AIPolishRules.canReplaceFullText(
      original: original, visibleBefore: visibleBefore)
    appendAIPolishDebugLog(AIPolishDebugLog.replacePrecheck(
      source: "fullText",
      original: original,
      current: visibleBefore,
      passed: precheck))
    guard precheck else {
      coordinator.panel?.showError(AIPolishRules.textChangedMessage)
      return
    }

    let requestID = coordinator.beginRequest()
    coordinator.isBusy = true
    coordinator.panel?.showLoading()
    refreshAIPolishButtons()

    coordinator.task = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let recaptured = try await self.captureAIPolishText(
          requestID: requestID, documentID: origin.documentID)
        guard !Task.isCancelled, coordinator.isCurrent(requestID) else { return }
        let currentProxy = self.textDocumentProxy
        let passed = AIPolishRules.canCommitFullTextReplacement(
          original: original,
          recaptured: recaptured,
          currentSelection: currentProxy.selectedText,
          visibleBefore: currentProxy.documentContextBeforeInput,
          expectedAfter: origin.after,
          currentAfter: currentProxy.documentContextAfterInput ?? "",
          sameDocument: currentProxy.documentIdentifier == origin.documentID)
        self.appendAIPolishDebugLog(AIPolishDebugLog.replacePrecheck(
          source: "fullText-recapture",
          original: original,
          current: recaptured,
          passed: passed), requestID: requestID)

        // 日志拼装之后重新同步核对；从最后一次检查到删除、插入之间不得 await。
        guard coordinator.isCurrent(requestID), !Task.isCancelled else { return }
        guard passed,
              currentProxy.documentIdentifier == origin.documentID,
              currentProxy.selectedText?.isEmpty ?? true,
              (currentProxy.documentContextAfterInput ?? "") == origin.after,
              AIPolishRules.canReplaceFullText(
                original: original,
                visibleBefore: currentProxy.documentContextBeforeInput)
        else {
          coordinator.isBusy = false
          coordinator.task = nil
          coordinator.panel?.setDebugLog(coordinator.debugLogText)
          coordinator.panel?.showError(AIPolishRules.textChangedMessage)
          self.refreshAIPolishButtons()
          return
        }
        self.deleteBackward(times: original.count)
        currentProxy.insertText(result)
        self.appendAIPolishDebugLog(AIPolishDebugLog.replaceApplied(
          source: "fullText",
          deleted: original.count,
          inserted: result.count,
          result: result), requestID: requestID)
        self.finishAIPolishReplacement()
      } catch {
        self.finishAIPolishFailure(error, requestID: requestID)
      }
    }
  }
}
