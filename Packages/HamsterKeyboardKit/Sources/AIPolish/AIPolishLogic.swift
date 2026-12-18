//
//  AIPolishLogic.swift
//  HamsterKeyboardKit
//
//  3.2.43: AI 润色的纯逻辑（无 UI、无网络，单测直接覆盖）。
//  - 启用判定：可见字符数（光标前 + 光标后）> 10、完全访问已开、
//    已填合法 https 地址、且当前处于 idle（非请求中/非结果态）。
//  - 状态机：idle → requesting(original) → result(original, polished)
//    「重新润色」从 result 回到 requesting 且始终重发 original；
//    「替换」前必须校验当前光标前文与 original 完全一致。
//

import Foundation

public enum AIPolishPhase: Equatable {
  case idle
  case requesting(original: String)
  case result(original: String, polished: String)
}

public struct AIPolishReplacement: Equatable {
  public let original: String
  public let polished: String

  public init(original: String, polished: String) {
    self.original = original
    self.polished = polished
  }
}

public enum AIPolishLogic {
  /// 启用阈值：可见字符数必须大于 10。
  public static let minimumVisibleCharacters = 10

  /// 可见字符数 = documentContextBeforeInput.count + documentContextAfterInput.count。
  public static func visibleCharacterCount(before: String?, after: String?) -> Int {
    (before ?? "").count + (after ?? "").count
  }

  public static func isEligibleText(before: String?, after: String?) -> Bool {
    visibleCharacterCount(before: before, after: after) > minimumVisibleCharacters
  }

  public static func isEnabled(
    hasFullAccess: Bool,
    url: URL?,
    before: String?,
    after: String?,
    phase: AIPolishPhase = .idle
  ) -> Bool {
    guard hasFullAccess, url != nil, phase == .idle else { return false }
    return isEligibleText(before: before, after: after)
  }
}

/// 纯状态机：所有迁移都带前置条件，非法迁移返回 false / nil。
public struct AIPolishStateMachine: Equatable {
  public private(set) var phase: AIPolishPhase = .idle

  public init() {}

  public var isShowingResult: Bool {
    if case .result = phase { return true }
    return false
  }

  public var isRequesting: Bool {
    if case .requesting = phase { return true }
    return false
  }

  public var resultPair: AIPolishReplacement? {
    guard case .result(let original, let polished) = phase else { return nil }
    return AIPolishReplacement(original: original, polished: polished)
  }

  /// idle → requesting(original)。空原文拒绝。
  @discardableResult
  public mutating func beginRequest(original: String) -> Bool {
    guard phase == .idle, !original.isEmpty else { return false }
    phase = .requesting(original: original)
    return true
  }

  /// requesting → result(original, polished)。结果去首尾空白，空结果拒绝。
  @discardableResult
  public mutating func receiveResult(polished: String) -> Bool {
    guard case .requesting(let original) = phase else { return false }
    let trimmed = polished.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    phase = .result(original: original, polished: trimmed)
    return true
  }

  /// requesting → idle（超时/失败/取消后恢复可用）。
  @discardableResult
  public mutating func fail() -> Bool {
    guard case .requesting = phase else { return false }
    phase = .idle
    return true
  }

  /// 任意非 idle → idle。
  @discardableResult
  public mutating func cancel() -> Bool {
    guard phase != .idle else { return false }
    phase = .idle
    return true
  }

  /// result → requesting(original)，返回要重发的原文（不是润色结果）。
  public mutating func retry() -> String? {
    guard case .result(let original, _) = phase else { return nil }
    phase = .requesting(original: original)
    return original
  }

  /// 结果态下校验原文：当前光标前文必须与发送时完全一致。
  public func replacement(currentBeforeInput: String?) -> AIPolishReplacement? {
    guard case .result(let original, let polished) = phase else { return nil }
    guard let current = currentBeforeInput, current == original else { return nil }
    return AIPolishReplacement(original: original, polished: polished)
  }

  /// 替换完成 → idle。
  @discardableResult
  public mutating func finishReplacement() -> Bool {
    guard case .result = phase else { return false }
    phase = .idle
    return true
  }
}
