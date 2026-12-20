//
//  AIPolishCursorRestore.swift
//  HamsterKeyboardKit
//
//  AI 润色纯逻辑光标恢复状态机（3.2.49/b59）：按句取文把光标向左移走后，
//  按句内小步/句界 1 格向右回移；每步确认宿主实际移动量，结束时用取文前
//  记录的 before + after 快照双确认。未恢复时明确报错，控制器据此放弃
//  替换、不动正文。只 import Foundation，可在 Linux 下抽文件验证。
//

import Foundation

/// 光标恢复失败原因（控制器转成人话提示，并保证不改正文）。
public enum AIPolishCursorRestoreError: Error, Equatable {
  case stuck
  case stepLimit
  case inconsistent
  case timeout
  case notRestored

  public var message: String {
    switch self {
    case .stuck: return "光标恢复失败（宿主未响应移动），正文未修改，请重试"
    case .stepLimit: return "光标恢复失败（步数过多），正文未修改，请重试"
    case .inconsistent: return "光标恢复失败（位置不一致），正文未修改，请重试"
    case .timeout: return "光标恢复超时，正文未修改，请重试"
    case .notRestored: return "光标未能恢复，正文未修改，请重试"
    }
  }
}

extension AIPolishCursorRestoreError: LocalizedError {
  public var errorDescription: String? { message }
}

public enum AIPolishCursorRestoreStepOutcome: Equatable {
  case advanced(realDisplacement: Int)
  case noMovement
  case inconsistent
}

/// 回移光标状态机（纯逻辑）。totalToRestore 是取文状态机给出的恢复目标距离，
/// 到达文首后可能已与捕获文本长度对齐；每步按确认的右移量扣减。
public struct AIPolishCursorRestoreState {
  /// 硬性步数上限（每步一次 adjustTextPosition 尝试）
  public static let maxSteps = 512
  /// 单步请求右移的最大格数（小步回移）
  public static let stepOffset = 16

  public let originalBefore: String
  public let originalAfter: String
  public let totalToRestore: Int
  /// 捕获正文中发现目标快照可能对应多个位置时启用。
  /// 此时不能只凭同一份 before/after 提前判定恢复成功。
  public let requiresDistanceConfirmation: Bool
  public private(set) var restored: Int
  public private(set) var steps: Int
  public private(set) var lastBefore: String
  public private(set) var lastAfter: String
  public private(set) var failure: AIPolishCursorRestoreError?

  public var remaining: Int { max(0, totalToRestore - restored) }

  /// 普通目标允许快照双确认后提前停止；重复目标还必须确认恢复距离。
  public var isConfirmed: Bool {
    isAtOriginal(
      before: lastBefore,
      after: lastAfter)
  }

  public var isFinished: Bool { isConfirmed }

  public func isAtOriginal(before: String, after: String) -> Bool {
    if requiresDistanceConfirmation, remaining != 0 {
      return false
    }

    return Self.matchesOriginal(
      before: before,
      after: after,
      originalBefore: originalBefore,
      originalAfter: originalAfter)
  }

  /// 仅识别确定存在的重复目标文本。
  /// 该判断是保守防护，不等于能够证明其他快照位置唯一。
  public static func hasAmbiguousTarget(
    capturedText: String,
    originalBefore: String,
    originalAfter: String
  ) -> Bool {
    guard originalAfter.isEmpty,
          !originalBefore.isEmpty,
          capturedText.hasSuffix(originalBefore)
    else {
      return false
    }

    let precedingText = capturedText.dropLast(originalBefore.count)
    return precedingText.contains(originalBefore)
  }

  /// 已满足目标确认条件立即停；距离耗尽后不再继续右移。
  public var shouldContinue: Bool {
    failure == nil && !isConfirmed && remaining > 0 && steps < Self.maxSteps
  }

  /// 句末标点：用于确认文末额外前缀是完整前文，避免上一句尾部恰好与
  /// originalBefore 同字时误判已回位（共享字回归）。
  private static let sentenceTerminators: Set<Character> = ["。", "！", "？", "!", "?", "\n"]

  /// 双确认：完全一致；或到文末（after 均空）且 before 以 originalBefore 结尾
  /// （before 若多出前缀，前缀须以句末标点收尾，确认是更早的完整句子而非同字巧合）。
  public static func matchesOriginal(
    before: String,
    after: String,
    originalBefore: String,
    originalAfter: String
  ) -> Bool {
    if before == originalBefore, after == originalAfter { return true }
    if originalAfter.isEmpty, after.isEmpty {
      if originalBefore.isEmpty { return before.isEmpty }
      guard before.hasSuffix(originalBefore) else { return false }
      if before == originalBefore { return true }
      let extra = before.dropLast(originalBefore.count)
      guard let last = extra.last, sentenceTerminators.contains(last) else { return false }
      return true
    }
    return false
  }

  /// 下一步应请求的右移格数：
  /// - 句内：不超过剩余量、小步上限与当前句 after 剩余长度（先走到句末）；
  /// - 句末（after 为空）：右移 1 格跨入下一句。
  public var nextRequestedOffset: Int {
    let remain = remaining
    guard remain > 0 else { return 0 }
    if lastAfter.isEmpty { return 1 }
    return min(remain, Self.stepOffset, lastAfter.count)
  }

  public init(
    originalBefore: String,
    originalAfter: String,
    moved: Int,
    currentBefore: String,
    currentAfter: String,
    requiresDistanceConfirmation: Bool = false
  ) {
    self.originalBefore = originalBefore
    self.originalAfter = originalAfter
    self.totalToRestore = max(0, moved)
    self.requiresDistanceConfirmation = requiresDistanceConfirmation
    self.restored = 0
    self.steps = 0
    self.lastBefore = currentBefore
    self.lastAfter = currentAfter
    self.failure = nil
  }

  /// 应用一次右移后的宿主快照。requestedRightOffset 为本次请求右移格数（正数）。
  @discardableResult
  public mutating func applyStep(
    newBefore: String,
    newAfter: String,
    requestedRightOffset: Int
  ) -> AIPolishCursorRestoreStepOutcome {
    guard shouldContinue else { return .noMovement }

    let oldBefore = lastBefore
    let oldAfter = lastAfter
    let oldSentence = oldBefore + oldAfter
    let newSentence = newBefore + newAfter

    guard newBefore != oldBefore || newAfter != oldAfter else {
      failure = .stuck
      return .noMovement
    }

    let limit = max(0, requestedRightOffset)
    let real: Int
    if oldAfter.isEmpty {
      // 3.2.49/b59：句末（after 为空）右移跨入下一句，真实位移就是请求量（1 格），
      // 绝不拿新句 before 长度充位移（b58 真机 68/42/56... 虚高根因）。
      guard newSentence != oldSentence else {
        failure = .inconsistent
        return .inconsistent
      }
      guard limit > 0 else {
        failure = .inconsistent
        return .inconsistent
      }
      real = limit
    } else if newSentence == oldSentence {
      // 同一句内右移：newBefore 必须是 oldBefore 的扩展，newAfter 是 oldAfter 去掉被跨过部分。
      guard newBefore.hasPrefix(oldBefore), newBefore.count > oldBefore.count else {
        failure = .inconsistent
        return .inconsistent
      }
      let movedPart = String(newBefore.dropFirst(oldBefore.count))
      guard newAfter == String(oldAfter.dropFirst(movedPart.count)) else {
        failure = .inconsistent
        return .inconsistent
      }
      real = movedPart.count
    } else {
      // 句内请求却跨了句界：旧光标到旧句末(oldAfter.count) + 新句首到新光标(newBefore.count)，
      // 但实际移动量不超过本次请求量，按请求量封顶防虚高。
      let computed = oldAfter.count + newBefore.count
      real = min(limit, computed)
      guard real > 0 else {
        failure = .inconsistent
        return .inconsistent
      }
    }

    // 3.2.49/b59：remaining 只作参考，不再用 real <= remaining 把真移动判成 inconsistent。
    guard real > 0 else {
      failure = .inconsistent
      return .inconsistent
    }

    steps += 1
    restored += real
    lastBefore = newBefore
    lastAfter = newAfter

    // 已双确认回位立即判成功；未回位且步数到顶才记 stepLimit。
    if !isConfirmed, steps >= Self.maxSteps {
      failure = .stepLimit
    }
    return .advanced(realDisplacement: real)
  }

  /// 最终确认与逐步确认共用 isAtOriginal；重复目标不能仅凭快照匹配成功，
  /// 距离清零也不能代替 before + after 双确认。
  public func confirmationError(
    currentBefore: String,
    currentAfter: String
  ) -> AIPolishCursorRestoreError? {
    if isAtOriginal(before: currentBefore, after: currentAfter) { return nil }
    if let failure { return failure }
    return .notRestored
  }

  // MARK: - 真实右移位移

  /// 右移后的真实位移：优先用 before 前缀差 / after 后缀差，句界跳变时
  /// 退回 suffix(newBefore)==prefix(oldAfter) 重叠匹配；绝不直接采信请求量。
  /// 3.2.49/b59 修复空串前缀/后缀恒真陷阱。
  public static func realRightDisplacement(
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    requestedRightOffset: Int
  ) -> Int {
    let limit = max(0, requestedRightOffset)
    guard limit > 0 else { return 0 }

    // 1) 右移 r 格后：newBefore = oldBefore + 被跨过的 r 字
    if !oldBefore.isEmpty, newBefore.hasPrefix(oldBefore) {
      let d = newBefore.count - oldBefore.count
      if d > 0, d <= limit { return d }
    }
    if oldBefore.isEmpty, !newBefore.isEmpty, !oldAfter.isEmpty,
       oldAfter.hasPrefix(newBefore) {
      let d = newBefore.count
      if d > 0, d <= limit { return d }
    }
    // 2) oldAfter = 被跨过的 r 字 + newAfter（newAfter 为空时不能走 hasSuffix("")）
    if !newAfter.isEmpty, oldAfter.hasSuffix(newAfter) {
      let d = oldAfter.count - newAfter.count
      if d > 0, d <= limit { return d }
    }
    // 3) 句界跳变：被跨过区域 = newBefore 后缀 = oldAfter 前缀
    let maxR = min(limit, newBefore.count, oldAfter.count)
    if maxR > 0 {
      for r in stride(from: maxR, through: 1, by: -1) {
        if newBefore.suffix(r) == oldAfter.prefix(r) { return r }
      }
    }
    return 0
  }
}
