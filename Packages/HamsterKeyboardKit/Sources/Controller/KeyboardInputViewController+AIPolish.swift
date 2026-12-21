//
//  KeyboardInputViewController+AIPolish.swift
//  HamsterKeyboardKit
//
//  AI 润色（3.2.56 + 全文取文）：门禁 → 有选区只润选区（b85 原样不动，
//  不移动光标）/ 无选区走 AIPolishFullTextDriver（按真实位移增量记录，
//  兼容宿主滑动窗口/多句重叠/重复句/光标在中间；超过 2000 字明确拒绝不截断）
//  → 请求 → 结果面板 → 替换/取消/重新润色。替换前必须重捕获并与原文逐字全等
//  才删除插入；任何一步不确定就放弃替换、保留原文。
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
  /// 取消请求不释放光标锁；旧任务完成恢复并清理后才允许下一轮取文。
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

  /// 取文口径：有非空选区用 selectedText（b85 不动）；无选区时合并光标两侧可见上下文
  /// 作为按钮可用门禁，避免光标在文首/句首时按钮误灰。
  func currentAIPolishCaptureText() -> String {
    let selected = textDocumentProxy.selectedText
    if AIPolishRules.chooseSource(selectedText: selected) == .selection {
      return selected ?? ""
    }
    let before = textDocumentProxy.documentContextBeforeInput ?? ""
    let after = textDocumentProxy.documentContextAfterInput ?? ""
    return before + after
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
      // 3.2.56: 选中文本由宿主 app 提供，返回什么润什么，输入法不再自行判断。
      startAIPolishRequest(text: selected, workerURL: url, source: .selection)
    case .fullText:
      // 无选区时走全文取文驱动（向左扫 + 回 P0 + 向右扫 + 回 P0），完整取文后再送润。
      startAIPolishFullTextRequest(workerURL: url)
    }
  }

  // MARK: - 无选区全文取文适配器

  @MainActor
  private final class ProxyAIPolishTextHost: AIPolishTextHost {
    private weak var controller: KeyboardInputViewController?
    private let requestID: Int
    private let expectedDocumentID: UUID

    init(
      controller: KeyboardInputViewController,
      requestID: Int,
      expectedDocumentID: UUID
    ) {
      self.controller = controller
      self.requestID = requestID
      self.expectedDocumentID = expectedDocumentID
    }

    var documentID: UUID {
      controller?.textDocumentProxy.documentIdentifier ?? UUID()
    }

    var selectedText: String? {
      controller?.textDocumentProxy.selectedText
    }

    var beforeInput: String {
      controller?.textDocumentProxy.documentContextBeforeInput ?? ""
    }

    var afterInput: String {
      controller?.textDocumentProxy.documentContextAfterInput ?? ""
    }

    func adjustCursor(by offset: Int) {
      controller?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
    }

    func canContinue() -> Bool {
      guard let controller else { return false }
      let coordinator = AIPolishCoordinator.shared
      return !Task.isCancelled
        && coordinator.isCurrent(requestID)
        && coordinator.cursorOwnerID == requestID
        && controller.textDocumentProxy.documentIdentifier == expectedDocumentID
        && (controller.textDocumentProxy.selectedText?.isEmpty ?? true)
    }

    func waitForChange(
      fromBefore: String,
      fromAfter: String,
      stepTimeout: TimeInterval,
      deadline: Date,
      allowSelection: Bool
    ) async -> Bool {
      let stepDeadline = Date().addingTimeInterval(stepTimeout)
      while Date() < stepDeadline, Date() < deadline {
        guard let controller else { return false }
        let coordinator = AIPolishCoordinator.shared
        guard coordinator.cursorOwnerID == requestID,
              controller.textDocumentProxy.documentIdentifier == expectedDocumentID,
              allowSelection || (controller.textDocumentProxy.selectedText?.isEmpty ?? true)
        else { return false }
        let proxy = controller.textDocumentProxy
        let currentB = proxy.documentContextBeforeInput ?? ""
        let currentA = proxy.documentContextAfterInput ?? ""
        if currentB != fromBefore || currentA != fromAfter { return true }
        // 即使业务任务已取消，已发出的光标移动仍须结算后再返回，避免留错位光标。
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            continuation.resume()
          }
        }
      }
      guard let controller else { return false }
      let proxy = controller.textDocumentProxy
      guard AIPolishCoordinator.shared.cursorOwnerID == requestID,
            proxy.documentIdentifier == expectedDocumentID,
            allowSelection || (proxy.selectedText?.isEmpty ?? true)
      else { return false }
      return (proxy.documentContextBeforeInput ?? "") != fromBefore
        || (proxy.documentContextAfterInput ?? "") != fromAfter
    }
  }

  /// 无选区全文入口：先完整取文并恢复光标到原位，再送 Workers 润色。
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
      guard coordinator.cursorOwnerID == nil else {
        self.finishAIPolishFailure(AIPolishError.busy, requestID: requestID)
        return
      }
      coordinator.cursorOwnerID = requestID
      defer {
        if coordinator.cursorOwnerID == requestID {
          coordinator.cursorOwnerID = nil
          self.refreshAIPolishButtons()
        }
      }
      let host = ProxyAIPolishTextHost(
        controller: self,
        requestID: requestID,
        expectedDocumentID: origin.documentID)
      do {
        let snapshot = try await AIPolishFullTextDriver.captureFullText(
          host: host,
          maxCharacters: AIPolishFullTextCaptureConfig.maxCharacters,
          stayAtEndForReplace: false,
          expectedDocumentID: origin.documentID,
          log: { [weak self] line in
            self?.appendAIPolishDebugLog(line, requestID: requestID)
          })
        guard coordinator.isCurrent(requestID), !Task.isCancelled else { return }
        let fullText = snapshot.fullText
        guard fullText.count <= AIPolishFullTextCaptureConfig.maxCharacters else {
          throw AIPolishFullTextError.tooLong
        }
        try self.validateAIPolishSend(text: fullText, workerURL: workerURL, requestID: requestID)
        coordinator.originalText = fullText
        self.appendAIPolishDebugLog(
          AIPolishDebugLog.textEvent("sent", text: fullText), requestID: requestID)
        let result = try await AIPolishClient.polish(text: fullText, workerURL: workerURL)
        self.finishAIPolishSuccess(result, requestID: requestID)
      } catch {
        self.finishAIPolishFailure(error, requestID: requestID)
      }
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
    if let fullTextError = error as? AIPolishFullTextError {
      if fullTextError == .cancelled {
        cancelAIPolish()
        return
      }
      coordinator.panel?.showError(fullTextError.message)
      refreshAIPolishButtons()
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

  /// 选区替换不移动光标；全文替换前核对文档、选区与光标两侧快照全等后同步替换。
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

  /// 全文替换：异步重捕获全文（停在文末）并与 original 逐字全等校验；
  /// 不通过则恢复光标回原位并放弃替换；通过后同一同步临界区内删除并插入，不再 await。
  @MainActor
  private func verifyAndReplaceAIPolishFullText(original: String, result: String) {
    let coordinator = AIPolishCoordinator.shared
    let proxy = textDocumentProxy
    guard !coordinator.isBusy, !coordinator.isCursorOperationActive,
          let origin = coordinator.origin,
          proxy.documentIdentifier == origin.documentID,
          proxy.selectedText?.isEmpty ?? true
    else {
      coordinator.panel?.showError(AIPolishRules.textChangedMessage)
      return
    }

    let requestID = coordinator.beginRequest()
    coordinator.isBusy = true
    coordinator.panel?.showLoading()
    refreshAIPolishButtons()

    coordinator.task = Task { @MainActor [weak self] in
      guard let self else { return }
      guard coordinator.cursorOwnerID == nil else {
        self.finishAIPolishFailure(AIPolishError.busy, requestID: requestID)
        return
      }
      coordinator.cursorOwnerID = requestID
      defer {
        if coordinator.cursorOwnerID == requestID {
          coordinator.cursorOwnerID = nil
          self.refreshAIPolishButtons()
        }
      }
      let host = ProxyAIPolishTextHost(
        controller: self,
        requestID: requestID,
        expectedDocumentID: origin.documentID)
      do {
        let prep = try await AIPolishFullTextDriver.verifyAndPrepareReplace(
          host: host,
          originalFullText: original,
          expectedDocumentID: origin.documentID,
          maxCharacters: AIPolishFullTextCaptureConfig.maxCharacters,
          log: { [weak self] line in
            self?.appendAIPolishDebugLog(line, requestID: requestID)
          })
        // 最终检查与 deleteBackward/insertText 之间不得有任何 await。
        guard coordinator.isCurrent(requestID), !Task.isCancelled else {
          if case .readyToReplace(let recaptured) = prep,
             recaptured.endedAtDocumentEnd, !recaptured.afterText.isEmpty {
            _ = await AIPolishFullTextDriver.restoreCursor(
              host: host,
              docID: origin.documentID,
              direction: .left,
              expectedText: recaptured.afterText,
              targetBefore: recaptured.originBefore,
              targetAfter: recaptured.originAfter)
          }
          return
        }
        switch prep {
        case .abortedTextChanged(let cursorRestored):
          coordinator.isBusy = false
          coordinator.task = nil
          let msg = cursorRestored
            ? AIPolishRules.textChangedMessage
            : AIPolishFullTextError.restoreFailed.message
          self.appendAIPolishDebugLog(AIPolishDebugLog.replacePrecheck(
            source: "fullText-recapture",
            original: original,
            current: nil,
            passed: false), requestID: requestID)
          coordinator.panel?.setDebugLog(coordinator.debugLogText)
          coordinator.panel?.showError(msg)
          self.refreshAIPolishButtons()
        case .readyToReplace(let recaptured):
          let currentProxy = self.textDocumentProxy
          let finalOK = AIPolishFullTextDriver.canCommitFullTextReplacement(
            originalFullText: original,
            recaptured: recaptured,
            currentDocumentID: currentProxy.documentIdentifier,
            expectedDocumentID: origin.documentID,
            currentSelection: currentProxy.selectedText,
            currentAfterInput: currentProxy.documentContextAfterInput ?? "")
          guard finalOK else {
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
        }
      } catch {
        self.finishAIPolishFailure(error, requestID: requestID)
      }
    }
  }
}
