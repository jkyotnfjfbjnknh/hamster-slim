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

/// 键盘扩展内 AI 润色的运行状态（面板与请求在途状态放协调器，不放在视图里）。
final class AIPolishCoordinator {
  static let shared = AIPolishCoordinator()

  var isBusy = false
  var originalText: String?
  var resultText: String?
  /// 本次润色来源：选区路径替换时绝不回退全文。
  var source: AIPolishSource = .fullText
  var task: Task<Void, Never>?
  weak var panel: AIPolishPanelView?

  /// 光标/选区变化版本号：分段取文等待 selectionDidChange 回调，
  /// 轮询兜底同时查版本号与快照变化。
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
      isBusy: AIPolishCoordinator.shared.isBusy)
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

  private func appendAIPolishDebugLog(_ line: String) {
    let coordinator = AIPolishCoordinator.shared
    coordinator.debugLogLines.append(line)
    coordinator.debugLogLines = AIPolishDebugLog.cappedLines(coordinator.debugLogLines)
    coordinator.panel?.setDebugLog(coordinator.debugLogText)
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
    guard !coordinator.isBusy else { return }
    guard let url = AIPolishStore.workerURL else { return }

    resetAIPolishDebugLog()
    let proxy = textDocumentProxy
    let selected = proxy.selectedText
    let before = proxy.documentContextBeforeInput
    let after = proxy.documentContextAfterInput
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
      // 3.2.49/b59：宿主 selectedText 可能被截断成首尾句双空格拼接；
      // 检测到疑似截断明确提示并停止，绝不静默送残文。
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
      // 选区超 2000 字明确拒绝，不截断、不出网。
      guard AIPolishRules.isSelectionWithinLimit(selected) else {
        coordinator.originalText = nil
        coordinator.resultText = nil
        coordinator.source = .fullText
        appendAIPolishDebugLog(AIPolishDebugLog.failure(
          stage: "gate",
          message: AIPolishRules.message(for: AIPolishError.selectionTooLong)))
        presentAIPolishPanel()
        coordinator.panel?.showError(AIPolishRules.message(for: AIPolishError.selectionTooLong))
        refreshAIPolishButtons()
        return
      }
      startAIPolishRequest(text: selected, workerURL: url, source: .selection)
    case .fullText:
      startAIPolishFullTextRequest(workerURL: url)
    }
  }

  /// 全文路径（3.2.44）：无选区时先分段取文、回移光标并双确认，再请求。
  private func startAIPolishFullTextRequest(workerURL: URL) {
    let coordinator = AIPolishCoordinator.shared
    coordinator.task?.cancel()
    let requestID = coordinator.beginRequest()
    coordinator.isBusy = true
    coordinator.source = .fullText
    coordinator.originalText = nil
    coordinator.resultText = nil
    presentAIPolishPanel()
    coordinator.panel?.showLoading()
    refreshAIPolishButtons()

    coordinator.task = Task { [weak self] in
      do {
        guard let self else { return }
        let text = try await self.captureAIPolishText()
        guard AIPolishRules.visibleCharacterCount(text) > AIPolishRules.minimumVisibleCharacters else {
          throw AIPolishError.notEnoughText
        }
        guard text.count <= AIPolishCaptureState.maxCharacters else {
          throw AIPolishTextCaptureError.incomplete
        }
        if Task.isCancelled { throw AIPolishError.cancelled }
        let stillCurrent = await MainActor.run { () -> Bool in
          let current = AIPolishCoordinator.shared
          guard current.isCurrent(requestID) else { return false }
          current.originalText = text
          return true
        }
        guard stillCurrent else { return }
        self.appendAIPolishDebugLog(AIPolishDebugLog.textEvent("sent", text: text))
        let result = try await AIPolishClient.polish(text: text, workerURL: workerURL)
        self.appendAIPolishDebugLog(AIPolishDebugLog.textEvent("worker-result", text: result))
        await MainActor.run {
          self.finishAIPolishSuccess(result, requestID: requestID)
        }
      } catch {
        await MainActor.run {
          self?.finishAIPolishFailure(error, requestID: requestID)
        }
      }
    }
  }

  // MARK: - 分段取文（3.2.44）与光标恢复（3.2.46）

  /// 无选区时向左分段取文：每步 adjustTextPosition(-N) 后等
  /// selectionDidChange 回调 + 轮询兜底，按真实位移拼接；结束时无论成败
  /// 都先回移光标并做 before+after 双确认。取不全或恢复失败均抛错，
  /// 绝不拿残缺文本或错位光标去润色/替换。
  @MainActor
  func captureAIPolishText() async throws -> String {
    let proxy = textDocumentProxy
    let initialBefore = proxy.documentContextBeforeInput ?? ""
    let initialAfter = proxy.documentContextAfterInput ?? ""
    let initialSelected = proxy.selectedText
    appendAIPolishDebugLog(AIPolishDebugLog.initialSnapshot(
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
      if Task.isCancelled {
        failure = AIPolishTextCaptureError.cancelled
        appendAIPolishDebugLog(AIPolishDebugLog.failure(stage: "capture", message: "cancelled"))
        break
      }
      if Date() >= totalDeadline {
        failure = AIPolishTextCaptureError.timeout
        appendAIPolishDebugLog(AIPolishDebugLog.failure(stage: "capture", message: "total-timeout"))
        break
      }
      let coordinator = AIPolishCoordinator.shared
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

      proxy.adjustTextPosition(byCharacterOffset: -requested)
      let changed = await waitForAIPolishSelectionChange(
        since: version,
        oldBefore: oldBefore,
        oldAfter: oldAfter,
        stepTimeout: AIPolishCaptureState.stepTimeout,
        totalDeadline: totalDeadline)
      if !changed {
        if Task.isCancelled {
          failure = AIPolishTextCaptureError.cancelled
          appendAIPolishDebugLog(AIPolishDebugLog.failure(stage: "capture", message: "wait-cancelled"))
          break
        }
        if !oldBefore.isEmpty || Date() >= totalDeadline {
          failure = AIPolishTextCaptureError.timeout
          appendAIPolishDebugLog(AIPolishDebugLog.failure(stage: "capture", message: "wait-timeout"))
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
      appendAIPolishDebugLog(AIPolishDebugLog.captureStep(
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

    appendAIPolishDebugLog(AIPolishDebugLog.captureFinish(
      capturedText: state.capturedText,
      isComplete: state.isComplete,
      isTruncated: state.isTruncated,
      reachedStart: state.reachedStart,
      totalMoved: state.totalMoved,
      steps: state.steps,
      failure: failure.map { String(describing: $0) },
      initialBeforeEmpty: initialBefore.isEmpty))

    // 3.2.46: 完整回移：小步 + 每步确认真实位移 + 最终 before/after 双确认。
    let restoreError = await restoreAIPolishCursorRight(
      by: state.totalMoved,
      originalBefore: initialBefore,
      originalAfter: initialAfter)
    if let restoreError {
      throw restoreError
    }

    if let failure { throw failure }
    return state.capturedText
  }

  /// 等 selectionDidChange 回调（版本号变化），并轮询快照变化兜底；
  /// 单步超时 + 总超时都设限，避免异步宿主卡死。恢复光标时即使任务被
  /// 取消也要尝试走完（ignoreCancellation = true），避免把光标留在左边。
  @MainActor
  func waitForAIPolishSelectionChange(
    since version: Int,
    oldBefore: String,
    oldAfter: String,
    stepTimeout: TimeInterval,
    totalDeadline: Date,
    ignoreCancellation: Bool = false
  ) async -> Bool {
    let coordinator = AIPolishCoordinator.shared
    let stepDeadline = Date().addingTimeInterval(stepTimeout)
    while Date() < stepDeadline, Date() < totalDeadline {
      if !ignoreCancellation, Task.isCancelled { return false }
      if coordinator.selectionChangeVersion != version { return true }
      let before = textDocumentProxy.documentContextBeforeInput ?? ""
      let after = textDocumentProxy.documentContextAfterInput ?? ""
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
    return false
  }

  /// 小步回移光标：每步等回调/轮询确认真实位移，最终与取文前记录的
  /// before+after 双确认。返回 nil 表示已恢复；否则返回具体错误，调用方
  /// 必须放弃后续替换、不动正文。
  @MainActor
  func restoreAIPolishCursorRight(
    by moved: Int,
    originalBefore: String,
    originalAfter: String
  ) async -> AIPolishCursorRestoreError? {
    let proxy = textDocumentProxy
    let currentBefore = proxy.documentContextBeforeInput ?? ""
    let currentAfter = proxy.documentContextAfterInput ?? ""
    var state = AIPolishCursorRestoreState(
      originalBefore: originalBefore,
      originalAfter: originalAfter,
      moved: moved,
      currentBefore: currentBefore,
      currentAfter: currentAfter)
    appendAIPolishDebugLog(AIPolishDebugLog.restoreStart(
      moved: moved,
      currentBefore: currentBefore,
      currentAfter: currentAfter,
      originalBefore: originalBefore,
      originalAfter: originalAfter))
    if moved <= 0 {
      let error = state.confirmationError(currentBefore: currentBefore, currentAfter: currentAfter)
      appendAIPolishDebugLog(AIPolishDebugLog.restoreConfirmation(
        errorText: error.map { String(describing: $0) },
        currentBefore: currentBefore,
        currentAfter: currentAfter,
        originalBefore: originalBefore,
        originalAfter: originalAfter))
      return error
    }

    let totalDeadline = Date().addingTimeInterval(AIPolishCaptureState.totalTimeout)
    while state.shouldContinue {
      if Date() >= totalDeadline {
        appendAIPolishDebugLog(AIPolishDebugLog.failure(stage: "restore", message: "timeout"))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining)
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        appendAIPolishDebugLog(AIPolishDebugLog.restoreConfirmation(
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

      proxy.adjustTextPosition(byCharacterOffset: requested)
      let changed = await waitForAIPolishSelectionChange(
        since: version,
        oldBefore: oldBefore,
        oldAfter: oldAfter,
        stepTimeout: AIPolishCaptureState.stepTimeout,
        totalDeadline: totalDeadline,
        ignoreCancellation: true)
      if !changed {
        appendAIPolishDebugLog(AIPolishDebugLog.failure(stage: "restore", message: "stuck-wait"))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining)
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        appendAIPolishDebugLog(AIPolishDebugLog.restoreConfirmation(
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
      appendAIPolishDebugLog(AIPolishDebugLog.restoreStep(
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
      // 3.2.49/b59：双确认匹配即停、判成功，不以 remaining 清零为必要条件。
      if confirmedNow { break }
      switch outcome {
      case .advanced:
        break
      case .noMovement:
        let error = state.failure ?? .stuck
        appendAIPolishDebugLog(AIPolishDebugLog.failure(
          stage: "restore",
          message: String(describing: error)))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining)
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        appendAIPolishDebugLog(AIPolishDebugLog.restoreConfirmation(
          errorText: String(describing: error),
          currentBefore: nowBefore,
          currentAfter: nowAfter,
          originalBefore: originalBefore,
          originalAfter: originalAfter))
        return error
      case .inconsistent:
        let error = state.failure ?? .inconsistent
        appendAIPolishDebugLog(AIPolishDebugLog.failure(
          stage: "restore",
          message: String(describing: error)))
        await bestEffortRestoreAIPolishCursor(
          originalBefore: originalBefore,
          originalAfter: originalAfter,
          remainingHint: state.remaining)
        let nowBefore = proxy.documentContextBeforeInput ?? ""
        let nowAfter = proxy.documentContextAfterInput ?? ""
        appendAIPolishDebugLog(AIPolishDebugLog.restoreConfirmation(
          errorText: String(describing: error),
          currentBefore: nowBefore,
          currentAfter: nowAfter,
          originalBefore: originalBefore,
          originalAfter: originalAfter))
        return error
      }
    }

    let finalBefore = proxy.documentContextBeforeInput ?? ""
    let finalAfter = proxy.documentContextAfterInput ?? ""
    let error = state.failure ?? state.confirmationError(
      currentBefore: finalBefore,
      currentAfter: finalAfter)
    appendAIPolishDebugLog(AIPolishDebugLog.restoreConfirmation(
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
    remainingHint: Int
  ) async {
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
      let offset = Self.recoveryRightOffset(
        before: before,
        after: after,
        originalBefore: originalBefore,
        originalAfter: originalAfter,
        remainingHint: hint)
      guard offset > 0 else { break }
      let coordinator = AIPolishCoordinator.shared
      let version = coordinator.selectionChangeVersion
      proxy.adjustTextPosition(byCharacterOffset: offset)
      _ = await waitForAIPolishSelectionChange(
        since: version,
        oldBefore: before,
        oldAfter: after,
        stepTimeout: 0.4,
        totalDeadline: deadline,
        ignoreCancellation: true)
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
      if hint > 0 { hint = max(0, hint - (actual > 0 ? actual : offset)) }
      if confirmed(before, after) { break }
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
    AIPolishCoordinator.shared.panel?.removeFromSuperview()
    AIPolishCoordinator.shared.panel = nil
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

    coordinator.task = Task { [weak self] in
      do {
        if Task.isCancelled { throw AIPolishError.cancelled }
        self?.appendAIPolishDebugLog(AIPolishDebugLog.textEvent("sent", text: text))
        let result = try await AIPolishClient.polish(text: text, workerURL: workerURL)
        self?.appendAIPolishDebugLog(AIPolishDebugLog.textEvent("worker-result", text: result))
        await MainActor.run {
          self?.finishAIPolishSuccess(result, requestID: requestID)
        }
      } catch {
        await MainActor.run {
          self?.finishAIPolishFailure(error, requestID: requestID)
        }
      }
    }
  }

  private func finishAIPolishSuccess(_ result: String, requestID: Int) {
    let coordinator = AIPolishCoordinator.shared
    guard coordinator.isCurrent(requestID) else { return }
    coordinator.isBusy = false
    coordinator.resultText = result
    coordinator.panel?.showResult(result)
    refreshAIPolishButtons()
  }

  private func finishAIPolishFailure(_ error: Error, requestID: Int) {
    let coordinator = AIPolishCoordinator.shared
    guard coordinator.isCurrent(requestID) else { return }
    coordinator.isBusy = false
    appendAIPolishDebugLog(AIPolishDebugLog.failure(
      stage: "request",
      message: String(describing: error)))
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
    guard !coordinator.isBusy, let original = coordinator.originalText else { return }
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

  /// 替换：选区路径重读选区全等才替换；全文路径在恢复光标后校验可见前文
  /// 是捕获原文的后缀（宿主只给最后一句也能过，不再用全等挡多句），
  /// 校验不过放弃不破坏正文；删除次数按捕获原文 Character 数。
  func replaceWithAIPolishResult() {
    let coordinator = AIPolishCoordinator.shared
    guard let original = coordinator.originalText, let result = coordinator.resultText else { return }
    let proxy = textDocumentProxy

    switch coordinator.source {
    case .selection:
      let currentSelection = proxy.selectedText
      let passed = AIPolishRules.canReplaceSelection(
        original: original,
        currentSelection: currentSelection)
      appendAIPolishDebugLog(AIPolishDebugLog.replacePrecheck(
        source: "selection",
        original: original,
        current: currentSelection,
        passed: passed))
      guard passed else {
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
      let visibleBefore = proxy.documentContextBeforeInput ?? ""
      let passed = AIPolishRules.canReplaceFullText(
        original: original,
        visibleBefore: visibleBefore)
      appendAIPolishDebugLog(AIPolishDebugLog.replacePrecheck(
        source: "fullText",
        original: original,
        current: visibleBefore,
        passed: passed))
      guard passed else {
        coordinator.panel?.showError(AIPolishRules.textChangedMessage)
        return
      }
      deleteBackward(times: original.count)
      proxy.insertText(result)
      appendAIPolishDebugLog(AIPolishDebugLog.replaceApplied(
        source: "fullText",
        deleted: original.count,
        inserted: result.count,
        result: result))
    }

    coordinator.originalText = nil
    coordinator.resultText = nil
    coordinator.source = .fullText
    dismissAIPolishPanel()
    refreshAIPolishButtons()
  }
}
