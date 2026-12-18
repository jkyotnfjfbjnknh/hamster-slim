//
//  AIPolishStore.swift
//  HamsterKeyboardKit
//
//  3.2.43: AI 润色状态持有者（状态机 + 网络请求 + 可见提示文案）。
//  - 请求中/结果态时 isEnabled 为 false（AI 键变灰不可按）。
//  - 超时/失败/取消恢复 idle，并重算 isEnabled（条件仍满足则重新可用）。
//  - 失败与原文变化放弃替换都通过 notice 给可见提示（不静默）。
//  - 这是键盘扩展新增的唯一 AI 联网出口（URLSessionAIPolishTransport）。
//

import Combine
import Foundation
import HamsterKit

public final class AIPolishStore: ObservableObject {
  /// 当前阶段（idle / requesting / result）。
  @Published public private(set) var phase: AIPolishPhase = .idle
  /// AI 键当前是否可用（可见字符数 > 10、完全访问已开、地址合法、非请求中/结果态）。
  /// 3.2.45: 有选区时按选区长度判定，无选区按全文长度判定。
  @Published public private(set) var isEnabled: Bool = false
  /// 可见提示（正在润色 / 失败原因 / 放弃替换原因），nil 表示无提示。
  @Published public var notice: String?

  private var machine = AIPolishStateMachine()
  private let transport: AIPolishTransport
  private let defaults: UserDefaults
  private var requestTask: Task<Void, Never>?
  private var requestSerial = 0
  private var noticeSerial = 0

  private var lastHasFullAccess = false
  private var lastBefore: String?
  private var lastAfter: String?
  private var lastSelectedText: String?
  private var lastURL: URL?
  private var lastToken: String?

  public init(transport: AIPolishTransport = URLSessionAIPolishTransport(), defaults: UserDefaults = .hamster) {
    self.transport = transport
    self.defaults = defaults
  }

  deinit {
    requestTask?.cancel()
  }

  public var isShowingResult: Bool { machine.isShowingResult }

  /// 3.2.45: 当前结果态对应的润色对象（selection / full），非结果态为 nil。
  public var resultTarget: AIPolishTarget? { machine.resultTarget }

  // MARK: - 可用性

  /// 文本/选区变化、键盘出现时调用：记下最新上下文并重算 AI 键是否可用。
  public func refreshAvailability(
    hasFullAccess: Bool,
    before: String?,
    after: String?,
    selectedText: String? = nil
  ) {
    lastHasFullAccess = hasFullAccess
    lastBefore = before
    lastAfter = after
    lastSelectedText = selectedText
    recomputeAvailability()
  }

  private func recomputeAvailability() {
    let url = AIPolishConfig.workersURL(from: defaults)
    let enabled = AIPolishLogic.isEnabled(
      hasFullAccess: lastHasFullAccess,
      url: url,
      before: lastBefore,
      after: lastAfter,
      selectedText: lastSelectedText,
      phase: machine.phase
    )
    if isEnabled != enabled { isEnabled = enabled }
  }

  private func publishPhase() {
    if phase != machine.phase { phase = machine.phase }
    recomputeAvailability()
  }

  // MARK: - 请求

  /// 发送润色请求（仅 idle 且原文非空时生效）。返回是否真的发出。
  @discardableResult
  public func request(
    original: String,
    url: URL,
    token: String? = nil,
    target: AIPolishTarget = .full
  ) -> Bool {
    guard isEnabled else { return false }
    guard machine.beginRequest(original: original, target: target) else { return false }
    lastURL = url
    lastToken = token
    noticeSerial += 1
    notice = "正在润色…"
    publishPhase()
    startTask(original: original, url: url, token: token)
    return true
  }

  /// 结果态下「重新润色」：对原文重发（不对结果二次润色）。
  @discardableResult
  public func retry() -> Bool {
    guard case .result = phase else { return false }
    let url = lastURL ?? AIPolishConfig.workersURL(from: defaults)
    guard let url else {
      showNotice("请先在主 App 设置 AI 润色地址")
      return false
    }
    guard let retried = machine.retry() else { return false }
    lastURL = url
    if lastToken == nil { lastToken = AIPolishConfig.token(from: defaults) }
    noticeSerial += 1
    notice = "正在润色…"
    publishPhase()
    startTask(original: retried, url: url, token: lastToken)
    return true
  }

  private func startTask(original: String, url: URL, token: String?) {
    requestTask?.cancel()
    requestSerial += 1
    let serial = requestSerial
    let transport = self.transport
    requestTask = Task { [weak self] in
      do {
        let request = try AIPolishProtocol.makeRequest(url: url, text: original, token: token)
        let (data, response) = try await transport.send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        let polished = try AIPolishProtocol.parseResponse(data: data, statusCode: status)
        await MainActor.run {
          guard let self, self.requestSerial == serial else { return }
          self.handleSuccess(polished: polished)
        }
      } catch {
        let mapped = AIPolishProtocol.mapError(error)
        await MainActor.run {
          guard let self, self.requestSerial == serial else { return }
          self.handleFailure(mapped)
        }
      }
    }
  }

  private func handleSuccess(polished: String) {
    guard machine.receiveResult(polished: polished) else {
      handleFailure(.invalidResponse)
      return
    }
    noticeSerial += 1
    notice = nil
    publishPhase()
  }

  private func handleFailure(_ error: AIPolishError) {
    guard machine.fail() else {
      publishPhase()
      return
    }
    publishPhase()
    if error == .cancelled {
      noticeSerial += 1
      notice = nil
      return
    }
    showNotice("润色失败：\(error.errorDescription ?? "未知错误")")
  }

  // MARK: - 结果操作

  /// 当前结果态下按最新光标前文校验替换条件；原文变了返回 nil。
  /// 选区模式一律返回 nil（选区模式走 replacement(currentSelection:)）。
  public func replacement(currentBeforeInput: String?) -> AIPolishReplacement? {
    machine.replacement(currentBeforeInput: currentBeforeInput)
  }

  /// 3.2.45: 选区模式结果态下按最新选区校验替换条件；选区变化/清空返回 nil。
  /// 全文模式一律返回 nil。
  public func replacement(currentSelection: String?) -> AIPolishReplacement? {
    machine.replacement(currentSelection: currentSelection)
  }

  /// 替换完成，恢复按键区并重算可用性。
  public func finishReplacement() {
    _ = machine.finishReplacement()
    noticeSerial += 1
    notice = nil
    publishPhase()
  }

  /// 取消/返回：取消在途请求并恢复按键区。
  public func cancel() {
    requestSerial += 1
    requestTask?.cancel()
    requestTask = nil
    _ = machine.cancel()
    noticeSerial += 1
    notice = nil
    publishPhase()
  }

  /// 放弃替换并提示（原文已变化时调用）。
  public func abandonReplacement(notice text: String) {
    cancel()
    showNotice(text)
  }

  /// 显示一条短暂可见提示（3 秒后自动消失）。
  public func showNotice(_ text: String) {
    noticeSerial += 1
    let serial = noticeSerial
    notice = text
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
      guard let self, self.noticeSerial == serial else { return }
      self.notice = nil
    }
  }
}
