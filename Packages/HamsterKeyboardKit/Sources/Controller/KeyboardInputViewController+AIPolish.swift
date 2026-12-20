//
//  KeyboardInputViewController+AIPolish.swift
//  HamsterKeyboardKit
//
//  AI 润色（3.2.55）：门禁 → 有选区只润选区（不动光标）/ 无选区直接取
//  documentContextBeforeInput 原样送润（不分段取文、不移动光标、不拼接，
//  宿主返回什么就润色什么）→ 请求 → 结果面板 → 替换/取消/重新润色。
//  替换前校验不通过一律放弃替换，不动正文。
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

  /// 取文口径（3.2.55）：有非空选区用 selectedText，否则直接用
  /// documentContextBeforeInput 原样送润（不再分段取文、不移动光标）；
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
    guard !coordinator.isBusy else { return }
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
      // 3.2.55：不选中时宿主返回什么就润色什么，不分段取文、不移动光标、不拼接。
      startAIPolishRequest(
        text: proxy.documentContextBeforeInput ?? "",
        workerURL: url,
        source: .fullText)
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

  /// 直接请求原文（选区、全文与重新润色共用）；两条路径都不移动光标。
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
    coordinator.panel?.showError(AIPolishRules.message(for: error))
    refreshAIPolishButtons()
  }

  // MARK: - 面板按钮

  /// 取消：关闭面板、取消在途请求、不改正文。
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
    guard !coordinator.isBusy,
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

  /// 选区替换不移动光标；全文替换前核对文档、选区与光标两侧快照全等后同步替换。
  func replaceWithAIPolishResult() {
    let coordinator = AIPolishCoordinator.shared
    guard !coordinator.isBusy,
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

  /// 3.2.55 全文替换：校验同文档、无选区、当前 before 与 original 全等、
  /// 当前 after 与 origin.after 全等；通过后同步删除并插入，不再异步重捕获。
  @MainActor
  private func verifyAndReplaceAIPolishFullText(original: String, result: String) {
    let coordinator = AIPolishCoordinator.shared
    let proxy = textDocumentProxy
    guard !coordinator.isBusy,
          let origin = coordinator.origin
    else {
      coordinator.panel?.showError(AIPolishRules.textChangedMessage)
      return
    }
    let currentBefore = proxy.documentContextBeforeInput
    let passed = proxy.documentIdentifier == origin.documentID
      && (proxy.selectedText?.isEmpty ?? true)
      && (currentBefore ?? "") == original
      && (proxy.documentContextAfterInput ?? "") == origin.after
    appendAIPolishDebugLog(AIPolishDebugLog.replacePrecheck(
      source: "fullText",
      original: original,
      current: currentBefore,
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
    finishAIPolishReplacement()
  }
}
