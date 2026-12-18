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

  /// 3.2.44: 扩展取文上限（按 Character 计，取光标前最近的一段）。
  /// 部分宿主 App 的 documentContextBeforeInput 只返回当前句/段，
  /// 通过 adjustTextPosition 向左分段探测来补齐；上限防止在长文档里无限移动光标。
  public static let maximumContextLength = 2000
  /// 最多向左探测的次数，避免宿主不响应光标移动时长时间占用主线程。
  public static let maximumBackwardCaptureSteps = 64

  /// 只保留末尾 `maxLength` 个 Character；maxLength <= 0 时返回空串。
  public static func suffixLimited(_ text: String, maxLength: Int) -> String {
    guard maxLength > 0 else { return "" }
    guard text.count > maxLength else { return text }
    return String(text.suffix(maxLength))
  }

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

/// 3.2.44: 光标向左分段扩展取文的纯状态。
/// - `chunk` 是当前光标位置（或最近一次探测位置）的 documentContextBeforeInput；
///   下一次向左移动的步长就是 `chunk.count`，这样新读到的 earlier 正好接在
///   captured 前面，不会重叠或漏字。
/// - `movedCharacters` 记录已经实际生效的向左移动总量，用于把光标原路移回。
/// - 超过 `maxLength` 时只保留离原光标最近的末尾部分，替换范围也随之缩小。
public struct AIPolishBackwardCaptureState: Equatable {
  public private(set) var captured: String
  public private(set) var chunk: String
  public private(set) var movedCharacters: Int = 0
  public let maxLength: Int

  public init(initialBefore: String, maxLength: Int = AIPolishLogic.maximumContextLength) {
    self.maxLength = maxLength
    self.chunk = initialBefore
    self.captured = AIPolishLogic.suffixLimited(initialBefore, maxLength: maxLength)
  }

  /// 下一次向左移动的字符数；nil 表示已到上限/已无前文，停止探测。
  public var nextBackwardOffset: Int? {
    guard maxLength > 0, !chunk.isEmpty, captured.count < maxLength else { return nil }
    return chunk.count
  }

  /// 确认某次向左移动确实生效后调用（宿主未响应移动时不要调用，免得回移过头）。
  public mutating func recordAppliedMove(offset: Int) {
    guard offset > 0 else { return }
    movedCharacters += offset
  }

  /// 接收在新光标位置读到的 earlier；空串视为已到文档开头/无进展。
  @discardableResult
  public mutating func acceptEarlierContext(_ earlier: String) -> Bool {
    guard !earlier.isEmpty else { return false }
    captured = AIPolishLogic.suffixLimited(earlier + captured, maxLength: maxLength)
    chunk = earlier
    return true
  }

  /// 把光标移回原位置的右移量。
  public var restoreOffset: Int { movedCharacters }
}

