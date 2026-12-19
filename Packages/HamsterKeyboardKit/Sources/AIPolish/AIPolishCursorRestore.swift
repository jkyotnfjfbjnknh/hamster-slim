//
//  AIPolishCursorRestore.swift
//  HamsterKeyboardKit
//
//  AI 润色纯逻辑光标恢复状态机（3.2.48/b58）：按句取文把光标向左移走后，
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

/// 回移光标状态机（纯逻辑）。totalToRestore 是取文时真实左移的格数，
/// 不是捕获文本长度；每步只按真实右移量扣减，不采信请求量。
public struct AIPolishCursorRestoreState {
  /// 硬性步数上限（每步一次 adjustTextPosition 尝试）
  public static let maxSteps = 512
  /// 单步请求右移的最大格数（小步回移）
  public static let stepOffset = 16

  public let originalBefore: String
  public let originalAfter: String
  public let totalToRestore: Int
  public private(set) var restored: Int
  public private(set) var steps: Int
  public private(set) var lastBefore: String
  public private(set) var lastAfter: String
  public private(set) var failure: AIPolishCursorRestoreError?

  public var remaining: Int { max(0, totalToRestore - restored) }
  public var isFinished: Bool { remaining == 0 }

  /// 是否还应继续右移。
  public var shouldContinue: Bool {
    failure == nil && remaining > 0 && steps < Self.maxSteps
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
    currentAfter: String
  ) {
    self.originalBefore = originalBefore
    self.originalAfter = originalAfter
    self.totalToRestore = max(0, moved)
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

    let real: Int
    if oldAfter.isEmpty {
      // 句末（after 为空）右移跨入下一句：新句 before 长度即实际右移量。
      guard newSentence != oldSentence else {
        failure = .inconsistent
        return .inconsistent
      }
      guard !newBefore.isEmpty else {
        failure = .inconsistent
        return .inconsistent
      }
      real = newBefore.count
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
      // 句内请求却跨了句界：旧光标到旧句末(oldAfter.count) + 新句首到新光标(newBefore.count)。
      let d = oldAfter.count + newBefore.count
      guard d > 0 else {
        failure = .inconsistent
        return .inconsistent
      }
      real = d
    }

    guard real > 0, real <= remaining else {
      failure = .inconsistent
      return .inconsistent
    }

    steps += 1
    restored += real
    lastBefore = newBefore
    lastAfter = newAfter

    if restored < totalToRestore, steps >= Self.maxSteps {
      failure = .stepLimit
    }
    return .advanced(realDisplacement: real)
  }

  /// 最终 before + after 双确认：位移已还清，且当前快照与取文前记录一致。
  /// 返回 nil 表示已恢复；否则返回具体失败原因。
  public func confirmationError(
    currentBefore: String,
    currentAfter: String
  ) -> AIPolishCursorRestoreError? {
    if let failure { return failure }
    guard remaining == 0 else { return .notRestored }
    guard currentBefore == originalBefore, currentAfter == originalAfter else {
      return .notRestored
    }
    return nil
  }

  // MARK: - 真实右移位移

  /// 右移后的真实位移：优先用 before 前缀差 / after 后缀差，句界跳变时
  /// 退回 suffix(newBefore)==prefix(oldAfter) 重叠匹配；绝不直接采信请求量。
  /// 3.2.48/b58 修复空串前缀/后缀恒真陷阱。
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
