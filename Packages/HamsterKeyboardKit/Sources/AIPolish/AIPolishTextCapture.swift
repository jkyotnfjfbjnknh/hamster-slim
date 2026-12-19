//
//  AIPolishTextCapture.swift
//  HamsterKeyboardKit
//
//  AI 润色纯逻辑分段取文（3.2.44）：宿主 documentContextBeforeInput
//  可能只给最后一句，adjustTextPosition 后异步更新且左移可能只生效
//  1 格。本文件只 import Foundation，负责按真实位移合并快照、去重、
//  句界补字、256 步上限、2000 字上限与明确标记是否取全，不碰 UIKit。
//

import Foundation

/// 分段取文失败原因（控制器转成人话提示，不拿残缺文本去润色）。
public enum AIPolishTextCaptureError: Error, Equatable {
  case incomplete
  case timeout
  case inconsistent
  case cancelled

  public var message: String {
    switch self {
    case .incomplete: return "读取全文失败，文本未取全，请重试"
    case .timeout: return "读取文本超时，请重试"
    case .inconsistent: return "读取文本失败，请重试"
    case .cancelled: return "已取消"
    }
  }
}

extension AIPolishTextCaptureError: LocalizedError {
  public var errorDescription: String? { message }
}

public enum AIPolishCaptureStepOutcome: Equatable {
  case advanced(realDisplacement: Int)
  case noMovement
  case inconsistent
}

/// 分段取文状态机（纯逻辑）：capturedText 始终是「原光标位置之前、
/// 连续到原光标的已捕获后缀」。每次左移后按真实位移推进 totalMoved，
/// 只有光标越过已捕获左边界时才把新文本接到左侧；越过句界时用
/// newAfter 前缀补齐 gap（如句号），避免丢字或按请求量盲目拼字。
public struct AIPolishCaptureState {
  /// 硬性步数上限（每步一次 adjustTextPosition 尝试）
  public static let maxSteps = 256
  /// 取文上限（字）
  public static let maxCharacters = 2000
  /// 单步请求左移的最大格数
  public static let stepOffset = 16
  /// 单步等待 selectionDidChange/快照变化的超时（秒）
  public static let stepTimeout: TimeInterval = 0.6
  /// 整段取文总超时（秒）
  public static let totalTimeout: TimeInterval = 8.0

  public private(set) var capturedText: String
  public private(set) var totalMoved: Int
  public private(set) var steps: Int
  public private(set) var isComplete: Bool
  public private(set) var stoppedByStepLimit: Bool
  public private(set) var stoppedByCharacterLimit: Bool
  public private(set) var stoppedByStuck: Bool
  public private(set) var stoppedByInconsistent: Bool
  public private(set) var lastBefore: String
  public private(set) var lastAfter: String

  /// 未取全（被任何上限/异常截停，或明确不一致）。
  public var isTruncated: Bool {
    !isComplete && (stoppedByStepLimit || stoppedByCharacterLimit || stoppedByStuck || stoppedByInconsistent)
  }

  /// 是否还应继续左移取文。
  public var shouldContinue: Bool {
    !isComplete
      && !stoppedByStepLimit
      && !stoppedByCharacterLimit
      && !stoppedByStuck
      && !stoppedByInconsistent
      && capturedText.count < Self.maxCharacters
      && steps < Self.maxSteps
  }

  public init(before: String, after: String) {
    capturedText = before
    totalMoved = 0
    steps = 0
    isComplete = before.isEmpty
    stoppedByStepLimit = false
    stoppedByCharacterLimit = before.count > Self.maxCharacters
    stoppedByStuck = false
    stoppedByInconsistent = false
    lastBefore = before
    lastAfter = after
  }

  /// 应用一次左移后的宿主快照。requestedLeftOffset 为本次请求左移格数（正数）。
  @discardableResult
  public mutating func applyStep(
    newBefore: String,
    newAfter: String,
    requestedLeftOffset: Int
  ) -> AIPolishCaptureStepOutcome {
    guard shouldContinue else {
      if !isComplete && steps >= Self.maxSteps {
        stoppedByStepLimit = true
      }
      return .noMovement
    }

    let oldBefore = lastBefore
    let oldAfter = lastAfter
    let real = Self.realDisplacement(
      oldBefore: oldBefore,
      oldAfter: oldAfter,
      newBefore: newBefore,
      newAfter: newAfter,
      requestedLeftOffset: requestedLeftOffset)

    guard real > 0 else {
      // 真实位移 0：明确停下，绝不空转死循环。
      lastBefore = newBefore
      lastAfter = newAfter
      stoppedByStuck = true
      return .noMovement
    }

    steps += 1
    totalMoved += real

    // extra > 0：光标已越过 capturedText 左边界 extra 格，
    // 这 extra 格夹在新光标与旧捕获起点之间，从 newAfter 前缀取回（含句号等边界字符）。
    let extra = totalMoved - capturedText.count
    if extra > 0 {
      guard extra <= real, newAfter.count >= extra else {
        stoppedByInconsistent = true
        return .inconsistent
      }
      // 若 oldBefore 足够长，交叉区（最后 real 格）必须与 newAfter 前缀一致。
      if oldBefore.count >= real {
        let crossedBefore = String(oldBefore.suffix(real))
        let crossedAfter = String(newAfter.prefix(real))
        if crossedBefore != crossedAfter {
          stoppedByInconsistent = true
          return .inconsistent
        }
      }
      let gap = String(newAfter.prefix(extra))
      let afterRest = newAfter.dropFirst(extra)
      let overlap = min(afterRest.count, capturedText.count)
      if overlap > 0,
         String(afterRest.prefix(overlap)) != String(capturedText.prefix(overlap)) {
        stoppedByInconsistent = true
        return .inconsistent
      }
      capturedText = newBefore + gap + capturedText
    } else if extra == 0 {
      // 光标正好到已捕获左边界：newBefore 是紧挨着左边的文本（可能跨句）。
      capturedText = newBefore + capturedText
    } else {
      // 光标仍在已捕获范围内：newBefore 应是已捕获前段的末尾，
      // 只校验不拼字，避免重复。
      let visibleLength = capturedText.count - totalMoved
      if visibleLength >= 0, !newBefore.isEmpty {
        let region = String(capturedText.prefix(visibleLength))
        if !region.hasSuffix(newBefore) {
          stoppedByInconsistent = true
          return .inconsistent
        }
      }
    }

    lastBefore = newBefore
    lastAfter = newAfter

    if newBefore.isEmpty, totalMoved >= capturedText.count {
      isComplete = true
    } else if newBefore.isEmpty, totalMoved < capturedText.count {
      // 已捕获里还有更早文本，但宿主说前面为空：状态不可信，停下标记未取全。
      stoppedByStuck = true
    }

    if capturedText.count > Self.maxCharacters {
      stoppedByCharacterLimit = true
    } else if capturedText.count == Self.maxCharacters, !isComplete {
      stoppedByCharacterLimit = true
    }
    if steps >= Self.maxSteps, !isComplete {
      stoppedByStepLimit = true
    }

    return .advanced(realDisplacement: real)
  }

  // MARK: - 真实位移

  /// 左移后的真实位移：优先用 after 后缀差 / before 前缀差，句界跳变时
  /// 退回 suffix(oldBefore)==prefix(newAfter) 重叠匹配；绝不直接采信请求量。
  public static func realDisplacement(
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    requestedLeftOffset: Int
  ) -> Int {
    let limit = max(0, requestedLeftOffset)
    guard limit > 0 else { return 0 }

    // 1) 左移 r 格后：newAfter = 被跨过的 r 字 + oldAfter
    if newAfter.hasSuffix(oldAfter) {
      let d = newAfter.count - oldAfter.count
      if d > 0, d <= limit { return d }
    }
    // 2) 同一句内：newBefore = oldBefore 去掉末尾 r 字
    if oldBefore.hasPrefix(newBefore) {
      let d = oldBefore.count - newBefore.count
      if d > 0, d <= limit { return d }
    }
    // 3) 句界跳变（newBefore 换到上一句）：被跨过区域 = oldBefore 后缀 = newAfter 前缀
    let maxR = min(limit, oldBefore.count, newAfter.count)
    if maxR > 0 {
      for r in stride(from: maxR, through: 1, by: -1) {
        if oldBefore.suffix(r) == newAfter.prefix(r) { return r }
      }
    }
    return 0
  }

  /// 右移（回移光标）后的真实位移：与左移对称。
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
    if newBefore.hasPrefix(oldBefore) {
      let d = newBefore.count - oldBefore.count
      if d > 0, d <= limit { return d }
    }
    // 2) oldAfter = 被跨过的 r 字 + newAfter
    if oldAfter.hasSuffix(newAfter) {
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
