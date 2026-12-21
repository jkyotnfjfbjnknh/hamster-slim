//
//  AIPolishFullTextCapture.swift
//  HamsterKeyboardKit
//
//  AI 润色无选区全文捕获与光标恢复纯逻辑（只 import Foundation，不依赖 UIKit，
//  可在 Linux 用 Swift 直接单测）。
//
//  核心设计（针对真机坐实的宿主滑动窗口 + 多句重叠 + 全选丢句）：
//  1) 不再按「整句前插 + 字符串去重」拼接，而是按每步真实跨越的字符增量
//     （crossed）记录：
//     - 向左扫描（从原光标 P0 走到文首 0）：每步左移 r 格，crossed = T[P_new..<P_old]，
//       前插到 capturedLeft；不变量：capturedLeft.count == distanceLeft 恒成立。
//     - 向右扫描（从原光标 P0 走到文末 docEnd）：与向左完全对称，crossed = T[P_old..<P_new]，
//       追加到 capturedRight；不变量：capturedRight.count == distanceRight 恒成立。
//  2) 杜绝记账虚高与重复拼接：
//     - 同一窗口移动优先用 before 前缀差（左）/ after 后缀差（右）并核对另一侧一致性；
//     - 宿主滑动窗口改变远端边界时，用 oldBefore.suffix(r) == newAfter.prefix(r)
//       （左）或 oldAfter.prefix(r) == newBefore.suffix(r)（右）并核对旧侧重叠，
//       只取真实跨越的 r 字，绝不整句前插、绝不拿新句长度充位移；
//     - 重复句不走后缀-前缀去重，每一格都按位移增量老老实实记下，绝不误删。
//  3) 恢复光标时沿已捕获文本 expectedSlice 逐步校验 crossed 内容 + 位移 + 快照，
//     即使全文全是重复句也能确认回到原位 P0。
//  4) 任一步不确定/不一致/超步数/超 2000 字/未达边界一律中止并标记原因；
//     超过 2000 字明确拒绝，绝不截断。
//

import Foundation

/// 全文捕获/恢复错误（控制器转成人话提示；失败时绝不修改正文）。
public enum AIPolishFullTextError: Error, Equatable {
  case tooLong
  case incomplete
  case timeout
  case inconsistent
  case restoreFailed
  case cancelled

  public var message: String {
    switch self {
    case .tooLong:
      return "全文超过 \(AIPolishFullTextCaptureConfig.maxCharacters) 字，未润色（不截断）"
    case .incomplete:
      return "全文未取全，已放弃润色，正文未修改"
    case .timeout:
      return "读取全文超时，已放弃润色，正文未修改"
    case .inconsistent:
      return "宿主文本变化或不一致，已放弃润色，正文未修改"
    case .restoreFailed:
      return "光标未能恢复原位，已放弃操作，正文未修改"
    case .cancelled:
      return "已取消"
    }
  }
}

extension AIPolishFullTextError: LocalizedError {
  public var errorDescription: String? { message }
}

/// 扫描方向。
public enum AIPolishScanDirection: Equatable {
  case left
  case right
}

/// 全文捕获配置参数。
public enum AIPolishFullTextCaptureConfig {
  /// 全文字符上限（Character 数）；超过立即拒绝，不截断。
  public static let maxCharacters = 2000
  /// 单步请求移动的最大格数。
  public static let stepOffset = 16
  /// 单方向最大步数（2000 字极短句场景下约每句 2~3 步，留足余量）。
  public static let maxStepsPerPhase = 1024
  /// 单步等待宿主快照变化的超时（秒）。
  public static let stepTimeout: TimeInterval = 0.6
  /// 单阶段（扫描或恢复）总超时（秒）。
  public static let phaseTimeout: TimeInterval = 8.0
  /// 失败尽力恢复时的超时（秒）。
  public static let recoveryTimeout: TimeInterval = 1.5
}

/// 单步位移与跨越文本的判定结果。
public enum AIPolishStepResult: Equatable {
  /// 真实移动 `distance` 格，跨越文本为 `crossed`（`crossed.count == distance`）。
  case advanced(distance: Int, crossed: String)
  /// 边界（before/after 为空）请求 1 格后快照无变化，确认到达文首/文末。
  case reachedBoundary
  /// 非边界处无变化，或已在终态。
  case noMovement
  /// 快照无法自洽地证明真实位移或跨越文本（宁可放弃，绝不猜字）。
  case inconsistent(reason: String)
}

/// 纯逻辑步进解析器：从前后两帧 (before, after) 快照推导真实位移与跨越文本。
/// 所有规则均保证返回值满足：`.advanced(d, s)` => `0 < d <= requested` && `s.count == d`。
public enum AIPolishStepAnalyzer {
  /// 检查向左移动后的 `newAfter` 剩余部分（去掉跨越的 `r` 字）是否与 `oldAfter` 兼容。
  /// 允许宿主滑动窗口在远端截断或扩展，但重叠前缀必须逐字相等。
  static func isLeftAfterCompatible(oldAfter: String, newAfterRemainder: Substring) -> (ok: Bool, overlap: Int) {
    if oldAfter.isEmpty || newAfterRemainder.isEmpty {
      return (true, 0)
    }
    let overlap = min(oldAfter.count, newAfterRemainder.count)
    return (oldAfter.prefix(overlap) == newAfterRemainder.prefix(overlap), overlap)
  }

  /// 检查向右移动后的 `newBefore` 剩余部分（去掉跨越的 `r` 字）是否与 `oldBefore` 兼容。
  static func isRightBeforeCompatible(oldBefore: String, newBeforeRemainder: Substring) -> (ok: Bool, overlap: Int) {
    if oldBefore.isEmpty || newBeforeRemainder.isEmpty {
      return (true, 0)
    }
    let overlap = min(oldBefore.count, newBeforeRemainder.count)
    return (oldBefore.suffix(overlap) == newBeforeRemainder.suffix(overlap), overlap)
  }

  /// 解析一次向左移动（`adjustTextPosition(byCharacterOffset: -requested)`）。
  public static func analyzeLeftStep(
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    requested: Int
  ) -> AIPolishStepResult {
    guard requested > 0 else {
      return .inconsistent(reason: "nonPositiveRequest")
    }

    // 快照未变化
    if newBefore == oldBefore && newAfter == oldAfter {
      if oldBefore.isEmpty && requested == 1 {
        return .reachedBoundary
      }
      return .noMovement
    }

    // 情况 1：oldBefore 为空（句首/窗口左界），本次请求左移 1 格跨越边界。
    if oldBefore.isEmpty {
      guard requested == 1 else {
        return .inconsistent(reason: "leftBoundaryRequestNotOne")
      }
      // 跨入上一句后，被跨过的 1 格必然紧跟在新光标右侧（newAfter 首字）。
      // 若宿主未返回该字符（例如某些输入框对 \n 边界返回空 after），宁可放弃不猜字。
      guard !newAfter.isEmpty else {
        return .inconsistent(reason: "leftBoundaryEmptyNewAfter")
      }
      let remainder = newAfter.dropFirst(1)
      let compat = isLeftAfterCompatible(oldAfter: oldAfter, newAfterRemainder: remainder)
      // 滑动窗口下 remainder 与 oldAfter 重叠必须一致；
      // 严格按句宿主跨入上一句时 remainder 为空，compat.ok == true。
      guard compat.ok else {
        return .inconsistent(reason: "leftBoundaryAfterMismatch")
      }
      return .advanced(distance: 1, crossed: String(newAfter.prefix(1)))
    }

    // 情况 2：同窗口内左移（oldBefore 缩短，newBefore 是其真前缀）。
    // 注意：重复句滑动窗口场景下（如 oldBefore = D+D, oldAfter = "",
    // newBefore = D+prefix, newAfter = suffix+D），newAfter 仍保留了更早的完整匹配；
    // 因此当存在与 oldAfter 兼容的更长跨越候选时，交由情况 3 优先取更大且一致的 r，
    // 绝不误把「重复句前移」当成「短位移」。
    var situation2Candidate: (distance: Int, crossed: String)?
    if oldBefore.hasPrefix(newBefore), newBefore.count < oldBefore.count {
      let movedCount = oldBefore.count - newBefore.count
      if movedCount <= requested {
        let movedPart = String(oldBefore.dropFirst(newBefore.count))
        // newAfter 至少应能与 movedPart 的前缀对齐（允许右端窗口截断或扩展）。
        let overlapMoved = min(movedPart.count, newAfter.count)
        let movedAligned = overlapMoved > 0
          && newAfter.prefix(overlapMoved) == movedPart.prefix(overlapMoved)
        if movedAligned {
          if newAfter.count > movedPart.count {
            let remainder = newAfter.dropFirst(movedPart.count)
            let compat = isLeftAfterCompatible(oldAfter: oldAfter, newAfterRemainder: remainder)
            if compat.ok {
              situation2Candidate = (movedCount, movedPart)
            }
          } else {
            situation2Candidate = (movedCount, movedPart)
          }
        }
      }
    }

    // 情况 4a：严格按句宿主（边界归上一句）：从句内左移刚好离开当前句进入上一句句末，
    // newAfter 变为空、newBefore 为上一句全文。仅当 requested == oldBefore.count
    // 且确实换了句时才按 oldBefore 结算（避免与 oldBefore 为空的模糊边界混淆）。
    if newAfter.isEmpty && !oldBefore.isEmpty && requested == oldBefore.count && newBefore != oldBefore {
      return .advanced(distance: oldBefore.count, crossed: oldBefore)
    }

    // 情况 4b：滑动窗口左跳刚好跨到 oldBefore 句首，右端裁掉了 oldBefore 的后缀，
    // 使得 newAfter 是 oldBefore 的非空真前缀（且 oldBefore.count == requested、
    // newBefore 并非 oldBefore 的前缀）。优先于重复句导致的短后缀巧合。
    if !newAfter.isEmpty && oldBefore.count == requested && newAfter.count < oldBefore.count
      && oldBefore.hasPrefix(newAfter) && !oldBefore.hasPrefix(newBefore) && newBefore != oldBefore
    {
      return .advanced(distance: oldBefore.count, crossed: oldBefore)
    }

    // 情况 3：滑动窗口左界前移（oldBefore 不是 newBefore 的前缀，或情况 2 疑似命中重复句）。
    // 被跨过文本 T[P_new..<P_old] 同时等于 oldBefore.suffix(r) 与 newAfter.prefix(r)。
    let maxR = min(requested, oldBefore.count, newAfter.count)
    var situation3Candidate: (r: Int, overlap: Int)?
    if maxR > 0 {
      var bestWithOverlap: (r: Int, overlap: Int)?
      var bestNoOverlap: Int?
      for r in stride(from: maxR, through: 1, by: -1) {
        if oldBefore.suffix(r) == newAfter.prefix(r) {
          let remainder = newAfter.dropFirst(r)
          let compat = isLeftAfterCompatible(oldAfter: oldAfter, newAfterRemainder: remainder)
          if compat.ok {
            if compat.overlap > 0 {
              if bestWithOverlap == nil {
                bestWithOverlap = (r, compat.overlap)
              }
            } else if bestNoOverlap == nil {
              bestNoOverlap = r
            }
          }
        }
      }
      if let fullR = bestNoOverlap, fullR == requested, newAfter.count == requested {
        situation3Candidate = (fullR, 0)
      } else if let best = bestWithOverlap {
        situation3Candidate = best
      } else if let r = bestNoOverlap {
        situation3Candidate = (r, 0)
      }
    }

    if let s2 = situation2Candidate {
      // 仅当情况 3 找到严格更大的自洽跨越（典型：重复句滑动窗口导致 oldBefore.hasPrefix(newBefore) 假阳性）时采用情况 3。
      if let s3 = situation3Candidate,
         s3.r > s2.distance,
         (s3.r == requested || newAfter.count > s2.distance + oldAfter.count)
      {
        return .advanced(distance: s3.r, crossed: String(newAfter.prefix(s3.r)))
      }
      return .advanced(distance: s2.distance, crossed: s2.crossed)
    }

    if let s3 = situation3Candidate {
      return .advanced(distance: s3.r, crossed: String(newAfter.prefix(s3.r)))
    }

    return .inconsistent(reason: "leftUnresolvableWindow")
  }

  /// 解析一次向右移动（`adjustTextPosition(byCharacterOffset: +requested)`）。
  /// 与 analyzeLeftStep 完全对称。
  public static func analyzeRightStep(
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    requested: Int
  ) -> AIPolishStepResult {
    guard requested > 0 else {
      return .inconsistent(reason: "nonPositiveRequest")
    }

    if newBefore == oldBefore && newAfter == oldAfter {
      if oldAfter.isEmpty && requested == 1 {
        return .reachedBoundary
      }
      return .noMovement
    }

    // 情况 1：oldAfter 为空（句末/窗口右界），本次请求右移 1 格跨入下一句。
    if oldAfter.isEmpty {
      guard requested == 1 else {
        return .inconsistent(reason: "rightBoundaryRequestNotOne")
      }
      guard !newBefore.isEmpty else {
        return .inconsistent(reason: "rightBoundaryEmptyNewBefore")
      }
      let remainder = newBefore.dropLast(1)
      let compat = isRightBeforeCompatible(oldBefore: oldBefore, newBeforeRemainder: remainder)
      guard compat.ok else {
        return .inconsistent(reason: "rightBoundaryBeforeMismatch")
      }
      return .advanced(distance: 1, crossed: String(newBefore.suffix(1)))
    }

    // 情况 2：同窗口内右移（oldAfter 从左缩短，newAfter 是其真后缀）。
    // 与向左对称：防止重复句滑动窗口把「完整跨越」误判成「短位移」。
    var situation2Candidate: (distance: Int, crossed: String)?
    if oldAfter.hasSuffix(newAfter), newAfter.count < oldAfter.count {
      let movedCount = oldAfter.count - newAfter.count
      if movedCount <= requested {
        let movedPart = String(oldAfter.prefix(movedCount))
        let overlapMoved = min(movedPart.count, newBefore.count)
        let movedAligned = overlapMoved > 0
          && newBefore.suffix(overlapMoved) == movedPart.suffix(overlapMoved)
        if movedAligned {
          if newBefore.count > movedPart.count {
            let remainder = newBefore.dropLast(movedPart.count)
            let compat = isRightBeforeCompatible(oldBefore: oldBefore, newBeforeRemainder: remainder)
            if compat.ok {
              situation2Candidate = (movedCount, movedPart)
            }
          } else {
            situation2Candidate = (movedCount, movedPart)
          }
        }
      }
    }

    // 情况 4a：严格按句宿主（边界归下一句）：从句内右移刚好跨入下一句句首，
    // newBefore 变为空、newAfter 为下一句全文。仅当 requested == oldAfter.count
    // 且确实换了句时才按 oldAfter 结算。
    if newBefore.isEmpty && !oldAfter.isEmpty && requested == oldAfter.count && newAfter != oldAfter {
      return .advanced(distance: oldAfter.count, crossed: oldAfter)
    }

    // 情况 4b：滑动窗口右跳刚好跨到 oldAfter 末尾，左端裁掉了 oldAfter 的前缀，
    // 使得 newBefore 是 oldAfter 的非空真后缀（且 oldAfter.count == requested、
    // newAfter 并非 oldAfter 的后缀）。优先于重复句导致的短前缀巧合。
    if !newBefore.isEmpty && oldAfter.count == requested && newBefore.count < oldAfter.count
      && oldAfter.hasSuffix(newBefore) && !oldAfter.hasSuffix(newAfter) && newAfter != oldAfter
    {
      return .advanced(distance: oldAfter.count, crossed: oldAfter)
    }

    // 情况 3：滑动窗口右界后移（oldAfter 不是 newAfter 的后缀，或情况 2 疑似命中重复句）。
    let maxR = min(requested, oldAfter.count, newBefore.count)
    var situation3Candidate: (r: Int, overlap: Int)?
    if maxR > 0 {
      var bestWithOverlap: (r: Int, overlap: Int)?
      var bestNoOverlap: Int?
      for r in stride(from: maxR, through: 1, by: -1) {
        if oldAfter.prefix(r) == newBefore.suffix(r) {
          let remainder = newBefore.dropLast(r)
          let compat = isRightBeforeCompatible(oldBefore: oldBefore, newBeforeRemainder: remainder)
          if compat.ok {
            if compat.overlap > 0 {
              if bestWithOverlap == nil {
                bestWithOverlap = (r, compat.overlap)
              }
            } else if bestNoOverlap == nil {
              bestNoOverlap = r
            }
          }
        }
      }
      if let fullR = bestNoOverlap, fullR == requested, newBefore.count == requested {
        situation3Candidate = (fullR, 0)
      } else if let best = bestWithOverlap {
        situation3Candidate = best
      } else if let r = bestNoOverlap {
        situation3Candidate = (r, 0)
      }
    }

    if let s2 = situation2Candidate {
      if let s3 = situation3Candidate,
         s3.r > s2.distance,
         (s3.r == requested || newBefore.count > s2.distance + oldBefore.count)
      {
        return .advanced(distance: s3.r, crossed: String(newBefore.suffix(s3.r)))
      }
      return .advanced(distance: s2.distance, crossed: s2.crossed)
    }

    if let s3 = situation3Candidate {
      return .advanced(distance: s3.r, crossed: String(newBefore.suffix(s3.r)))
    }

    return .inconsistent(reason: "rightUnresolvableWindow")
  }
}

/// 单向扫描状态机（向左扫到文首，或向右扫到文末）。
/// 严格不变量：`captured.count == distanceMoved` 恒成立。
public struct AIPolishDirectionalScanner {
  public let direction: AIPolishScanDirection
  /// 允许本次扫描额外积累的字符上限（例如全文 2000 减去另一侧已捕获长度）。
  public let maxCharacters: Int
  public let maxSteps: Int
  public let stepOffset: Int

  public private(set) var captured: String = ""
  public private(set) var distanceMoved: Int = 0
  public private(set) var steps: Int = 0
  public private(set) var lastBefore: String
  public private(set) var lastAfter: String
  public private(set) var reachedBoundary: Bool = false
  public private(set) var failure: AIPolishFullTextError?
  public private(set) var lastFailureReason: String?

  public var isComplete: Bool {
    reachedBoundary && failure == nil
  }

  public var shouldContinue: Bool {
    failure == nil && !reachedBoundary && steps < maxSteps && captured.count <= maxCharacters
  }

  /// 下一步应请求的移动格数（正整数；控制器在向左时取负）。
  /// 在严格按句宿主上，若另一侧为空且本侧超过 1 字，先停在句界前 1 格再跨句，
  /// 避免连续两句完全相同时跨整句产生相同快照被误判为卡住。
  public var nextRequestedOffset: Int {
    guard shouldContinue else { return 0 }
    let edge = direction == .left ? lastBefore : lastAfter
    let opposite = direction == .left ? lastAfter : lastBefore
    if edge.isEmpty { return 1 }
    if opposite.isEmpty && edge.count > 1 {
      return min(stepOffset, edge.count - 1)
    }
    return min(stepOffset, edge.count)
  }

  public init(
    direction: AIPolishScanDirection,
    initialBefore: String,
    initialAfter: String,
    maxCharacters: Int = AIPolishFullTextCaptureConfig.maxCharacters,
    maxSteps: Int = AIPolishFullTextCaptureConfig.maxStepsPerPhase,
    stepOffset: Int = AIPolishFullTextCaptureConfig.stepOffset
  ) {
    self.direction = direction
    self.maxCharacters = max(0, maxCharacters)
    self.maxSteps = max(1, maxSteps)
    self.stepOffset = max(1, stepOffset)
    self.lastBefore = initialBefore
    self.lastAfter = initialAfter
  }

  /// 控制器在边界（before/after 为空）等待单步超时但未达总超时时调用，确认到达文档边界。
  public mutating func markReachedBoundaryFromTimeout() {
    let edge = direction == .left ? lastBefore : lastAfter
    guard edge.isEmpty, failure == nil else {
      failure = .timeout
      return
    }
    reachedBoundary = true
  }

  @discardableResult
  public mutating func applyStep(
    newBefore: String,
    newAfter: String,
    requested: Int
  ) -> AIPolishStepResult {
    guard shouldContinue else {
      if !reachedBoundary && failure == nil && steps >= maxSteps {
        failure = .incomplete
        lastFailureReason = "stepLimit"
      }
      return .noMovement
    }

    let result: AIPolishStepResult
    switch direction {
    case .left:
      result = AIPolishStepAnalyzer.analyzeLeftStep(
        oldBefore: lastBefore,
        oldAfter: lastAfter,
        newBefore: newBefore,
        newAfter: newAfter,
        requested: requested)
    case .right:
      result = AIPolishStepAnalyzer.analyzeRightStep(
        oldBefore: lastBefore,
        oldAfter: lastAfter,
        newBefore: newBefore,
        newAfter: newAfter,
        requested: requested)
    }

    steps += 1
    switch result {
    case .advanced(let distance, let crossed):
      precondition(crossed.count == distance)
      switch direction {
      case .left:
        captured = crossed + captured
      case .right:
        captured += crossed
      }
      distanceMoved += distance
      lastBefore = newBefore
      lastAfter = newAfter
      if captured.count > maxCharacters {
        failure = .tooLong
        lastFailureReason = "characterLimit(\(captured.count)>\(maxCharacters))"
      } else if steps >= maxSteps {
        failure = .incomplete
        lastFailureReason = "stepLimit"
      }
    case .reachedBoundary:
      lastBefore = newBefore
      lastAfter = newAfter
      reachedBoundary = true
    case .noMovement:
      lastBefore = newBefore
      lastAfter = newAfter
      failure = .incomplete
      lastFailureReason = "noMovement"
    case .inconsistent(let reason):
      lastBefore = newBefore
      lastAfter = newAfter
      failure = .inconsistent
      lastFailureReason = reason
    }
    return result
  }
}

/// 沿已知文本 `expectedText` 回移光标的纯逻辑状态机。
/// 例如：向左扫出 `leftText` 后，光标在文首 `0`，调用方用 `direction: .right`,
/// `expectedText: leftText` 走回原光标 `P0`；每步核对跨越字符与 expectedText 切片全等，
/// 彻底杜绝重复句误停。
public struct AIPolishCursorReturner {
  public let direction: AIPolishScanDirection
  public let expectedChars: [Character]
  public let targetBefore: String
  public let targetAfter: String
  public let maxSteps: Int
  public let stepOffset: Int

  public private(set) var restored: Int = 0
  public private(set) var steps: Int = 0
  public private(set) var lastBefore: String
  public private(set) var lastAfter: String
  public private(set) var failure: AIPolishFullTextError?
  public private(set) var lastFailureReason: String?

  public var totalDistance: Int { expectedChars.count }
  public var remaining: Int { max(0, totalDistance - restored) }

  /// 只有距离精确归零且最终 before/after 与目标快照完全一致才算恢复成功。
  public var isRestored: Bool {
    failure == nil && remaining == 0 && matchesTarget(before: lastBefore, after: lastAfter)
  }

  public var shouldContinue: Bool {
    failure == nil && remaining > 0 && steps < maxSteps
  }

  public var nextRequestedOffset: Int {
    guard shouldContinue else { return 0 }
    let edge = direction == .left ? lastBefore : lastAfter
    let opposite = direction == .left ? lastAfter : lastBefore
    if edge.isEmpty { return 1 }
    // 严格按句宿主连续重复句防护：另一侧为空且剩余距离跨过整句时，先停在句界前 1 格，
    // 保证新旧快照必然不同，不被 waitForChange 误判为卡住。
    if opposite.isEmpty && edge.count > 1 && remaining >= edge.count {
      return min(remaining, stepOffset, edge.count - 1)
    }
    return min(remaining, stepOffset, edge.count)
  }

  public init(
    direction: AIPolishScanDirection,
    expectedText: String,
    currentBefore: String,
    currentAfter: String,
    targetBefore: String,
    targetAfter: String,
    maxSteps: Int = AIPolishFullTextCaptureConfig.maxStepsPerPhase,
    stepOffset: Int = AIPolishFullTextCaptureConfig.stepOffset
  ) {
    self.direction = direction
    self.expectedChars = Array(expectedText)
    self.lastBefore = currentBefore
    self.lastAfter = currentAfter
    self.targetBefore = targetBefore
    self.targetAfter = targetAfter
    self.maxSteps = max(1, maxSteps)
    self.stepOffset = max(1, stepOffset)
  }

  public func matchesTarget(before: String, after: String) -> Bool {
    before == targetBefore && after == targetAfter
  }

  @discardableResult
  public mutating func applyStep(
    newBefore: String,
    newAfter: String,
    requested: Int
  ) -> AIPolishStepResult {
    guard shouldContinue else {
      if remaining > 0 && failure == nil && steps >= maxSteps {
        failure = .restoreFailed
        lastFailureReason = "stepLimit"
      }
      return .noMovement
    }

    let result: AIPolishStepResult
    switch direction {
    case .left:
      result = AIPolishStepAnalyzer.analyzeLeftStep(
        oldBefore: lastBefore,
        oldAfter: lastAfter,
        newBefore: newBefore,
        newAfter: newAfter,
        requested: requested)
    case .right:
      result = AIPolishStepAnalyzer.analyzeRightStep(
        oldBefore: lastBefore,
        oldAfter: lastAfter,
        newBefore: newBefore,
        newAfter: newAfter,
        requested: requested)
    }

    steps += 1
    switch result {
    case .advanced(let distance, let crossed):
      guard distance <= remaining else {
        failure = .restoreFailed
        lastFailureReason = "overshot(\(distance)>\(remaining))"
        lastBefore = newBefore
        lastAfter = newAfter
        return .inconsistent(reason: lastFailureReason!)
      }
      let expectedSlice: String
      switch direction {
      case .right:
        expectedSlice = String(expectedChars[restored ..< (restored + distance)])
      case .left:
        let end = totalDistance - restored
        expectedSlice = String(expectedChars[(end - distance) ..< end])
      }
      guard crossed == expectedSlice else {
        failure = .restoreFailed
        lastFailureReason = "contentMismatch"
        lastBefore = newBefore
        lastAfter = newAfter
        return .inconsistent(reason: "contentMismatch")
      }
      restored += distance
      lastBefore = newBefore
      lastAfter = newAfter
      if remaining == 0 && !matchesTarget(before: newBefore, after: newAfter) {
        failure = .restoreFailed
        lastFailureReason = "snapshotMismatchAtZero"
      } else if remaining > 0 && steps >= maxSteps {
        failure = .restoreFailed
        lastFailureReason = "stepLimit"
      }
    case .reachedBoundary:
      lastBefore = newBefore
      lastAfter = newAfter
      if remaining > 0 {
        failure = .restoreFailed
        lastFailureReason = "prematureBoundary(remaining=\(remaining))"
      }
    case .noMovement:
      lastBefore = newBefore
      lastAfter = newAfter
      failure = .restoreFailed
      lastFailureReason = "noMovement"
    case .inconsistent(let reason):
      lastBefore = newBefore
      lastAfter = newAfter
      failure = .restoreFailed
      lastFailureReason = reason
    }
    return result
  }
}

/// 全文捕获结果（可供替换前重捕获比对与光标定位决策）。
public struct AIPolishFullTextSnapshot: Equatable {
  /// 光标原位 P0 左侧全文。
  public let beforeText: String
  /// 光标原位 P0 右侧全文。
  public let afterText: String
  /// 完整全文 = beforeText + afterText。
  public var fullText: String { beforeText + afterText }
  /// 初始光标 P0 的快照。
  public let originBefore: String
  public let originAfter: String
  /// 是否在文末（afterText 为空）。
  public var isCursorAtEnd: Bool { afterText.isEmpty }
  /// 若替换前重捕获选择停在文末（以便安全执行 deleteBackward），标记为 true。
  public let endedAtDocumentEnd: Bool

  public init(
    beforeText: String,
    afterText: String,
    originBefore: String,
    originAfter: String,
    endedAtDocumentEnd: Bool = false
  ) {
    self.beforeText = beforeText
    self.afterText = afterText
    self.originBefore = originBefore
    self.originAfter = originAfter
    self.endedAtDocumentEnd = endedAtDocumentEnd
  }
}

/// 抽象宿主接口（纯协议，无 UIKit 依赖）：真机由 UITextDocumentProxy 适配器实现，
/// 单测由假宿主实现。
public protocol AIPolishTextHost {
  var documentID: UUID { get }
  var selectedText: String? { get }
  var beforeInput: String { get }
  var afterInput: String { get }
  /// 请求移动光标（负左正右）。
  func adjustCursor(by offset: Int)
  /// 等待快照变化或单步超时；返回 true 表示快照已发生改变。
  func waitForChange(fromBefore: String, fromAfter: String, stepTimeout: TimeInterval, deadline: Date) async -> Bool
  /// 当前是否仍允许继续操作（未取消、未切文档、无新选区）。
  func canContinue() -> Bool
}

/// 完整编排：向左扫全文 -> 恢复到 P0 -> 向右扫全文 -> 恢复到 P0（或按需停在文末准备替换）。
/// 无论成功/失败/超限，默认都尽力把光标恢复到 P0；只有在 `stayAtEndForReplace == true`
/// 且全文捕获完整时才停在文末，便于调用方同步核对后无 await 地 deleteBackward + insertText。
public enum AIPolishFullTextDriver {
  public static func captureFullText(
    host: AIPolishTextHost,
    maxCharacters: Int = AIPolishFullTextCaptureConfig.maxCharacters,
    stayAtEndForReplace: Bool = false,
    expectedDocumentID: UUID? = nil,
    log: ((String) -> Void)? = nil
  ) async throws -> AIPolishFullTextSnapshot {
    let docID = expectedDocumentID ?? host.documentID
    guard host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
      throw AIPolishFullTextError.inconsistent
    }
    let originBefore = host.beforeInput
    let originAfter = host.afterInput
    log?("[ft-init] beforeLen=\(originBefore.count) afterLen=\(originAfter.count) stayAtEnd=\(stayAtEndForReplace)")

    // 快速拒绝：初始可见上下文已超 2000 字时，不移动光标直接报超限。
    if originBefore.count + originAfter.count > maxCharacters {
      log?("[ft-reject] initial visible context exceeds limit \(originBefore.count + originAfter.count)>\(maxCharacters)")
      throw AIPolishFullTextError.tooLong
    }

    // ---------- 阶段 1：向左扫描 [0 ..< P0] ----------
    var leftScanner = AIPolishDirectionalScanner(
      direction: .left,
      initialBefore: originBefore,
      initialAfter: originAfter,
      maxCharacters: maxCharacters)
    let leftDeadline = Date().addingTimeInterval(AIPolishFullTextCaptureConfig.phaseTimeout)
    var leftError: AIPolishFullTextError?

    while leftScanner.shouldContinue {
      guard host.canContinue(), host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
        leftError = .cancelled
        break
      }
      if Date() >= leftDeadline {
        leftError = .timeout
        break
      }
      let req = leftScanner.nextRequestedOffset
      let oldB = leftScanner.lastBefore
      let oldA = leftScanner.lastAfter
      host.adjustCursor(by: -req)
      let changed = await host.waitForChange(
        fromBefore: oldB,
        fromAfter: oldA,
        stepTimeout: AIPolishFullTextCaptureConfig.stepTimeout,
        deadline: leftDeadline)
      guard host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
        throw AIPolishFullTextError.inconsistent
      }
      if !changed {
        if !host.canContinue() {
          leftError = .cancelled
          break
        }
        if oldB.isEmpty && req == 1 && Date() < leftDeadline {
          leftScanner.markReachedBoundaryFromTimeout()
          break
        }
        leftError = .timeout
        break
      }
      let stepRes = leftScanner.applyStep(newBefore: host.beforeInput, newAfter: host.afterInput, requested: req)
      log?("[ft-left step=\(leftScanner.steps)] req=-\(req) res=\(stepRes) dist=\(leftScanner.distanceMoved) len=\(leftScanner.captured.count)")
      if let err = leftScanner.failure {
        leftError = err
        break
      }
    }
    if leftError == nil && !leftScanner.isComplete {
      leftError = leftScanner.failure ?? .incomplete
    }

    // ---------- 阶段 2：从当前位置向右恢复回 P0 ----------
    let leftRestoreOK = await restoreCursor(
      host: host,
      docID: docID,
      direction: .right,
      expectedText: leftScanner.captured,
      targetBefore: originBefore,
      targetAfter: originAfter,
      log: log)
    guard leftRestoreOK else {
      log?("[ft-fail] left-phase restore failed")
      throw AIPolishFullTextError.restoreFailed
    }
    if let leftError {
      log?("[ft-fail] left-phase error=\(leftError) reason=\(leftScanner.lastFailureReason ?? "none")")
      throw leftError
    }

    // ---------- 阶段 3：向右扫描 [P0 ..< docEnd] ----------
    let remainingBudget = maxCharacters - leftScanner.captured.count
    var rightScanner = AIPolishDirectionalScanner(
      direction: .right,
      initialBefore: originBefore,
      initialAfter: originAfter,
      maxCharacters: remainingBudget)
    let rightDeadline = Date().addingTimeInterval(AIPolishFullTextCaptureConfig.phaseTimeout)
    var rightError: AIPolishFullTextError?

    while rightScanner.shouldContinue {
      guard host.canContinue(), host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
        rightError = .cancelled
        break
      }
      if Date() >= rightDeadline {
        rightError = .timeout
        break
      }
      let req = rightScanner.nextRequestedOffset
      let oldB = rightScanner.lastBefore
      let oldA = rightScanner.lastAfter
      host.adjustCursor(by: req)
      let changed = await host.waitForChange(
        fromBefore: oldB,
        fromAfter: oldA,
        stepTimeout: AIPolishFullTextCaptureConfig.stepTimeout,
        deadline: rightDeadline)
      guard host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
        throw AIPolishFullTextError.inconsistent
      }
      if !changed {
        if !host.canContinue() {
          rightError = .cancelled
          break
        }
        if oldA.isEmpty && req == 1 && Date() < rightDeadline {
          rightScanner.markReachedBoundaryFromTimeout()
          break
        }
        rightError = .timeout
        break
      }
      let stepRes = rightScanner.applyStep(newBefore: host.beforeInput, newAfter: host.afterInput, requested: req)
      log?("[ft-right step=\(rightScanner.steps)] req=+\(req) res=\(stepRes) dist=\(rightScanner.distanceMoved) len=\(rightScanner.captured.count)")
      if let err = rightScanner.failure {
        rightError = err
        break
      }
    }
    if rightError == nil && !rightScanner.isComplete {
      rightError = rightScanner.failure ?? .incomplete
    }

    // 决定是否停在文末（仅在成功 + stayAtEndForReplace 为 true 时）
    let shouldStayAtEnd = stayAtEndForReplace && rightError == nil && rightScanner.isComplete
    if !shouldStayAtEnd {
      // ---------- 阶段 4：向左恢复回 P0 ----------
      if rightScanner.distanceMoved > 0 {
        let rightRestoreOK = await restoreCursor(
          host: host,
          docID: docID,
          direction: .left,
          expectedText: rightScanner.captured,
          targetBefore: originBefore,
          targetAfter: originAfter,
          log: log)
        guard rightRestoreOK else {
          log?("[ft-fail] right-phase restore failed")
          throw AIPolishFullTextError.restoreFailed
        }
      } else if host.beforeInput != originBefore || host.afterInput != originAfter {
        throw AIPolishFullTextError.restoreFailed
      }
    }

    if let rightError {
      log?("[ft-fail] right-phase error=\(rightError) reason=\(rightScanner.lastFailureReason ?? "none")")
      throw rightError
    }

    let snapshot = AIPolishFullTextSnapshot(
      beforeText: leftScanner.captured,
      afterText: rightScanner.captured,
      originBefore: originBefore,
      originAfter: originAfter,
      endedAtDocumentEnd: shouldStayAtEnd)
    log?("[ft-done] beforeLen=\(snapshot.beforeText.count) afterLen=\(snapshot.afterText.count) fullLen=\(snapshot.fullText.count) atEnd=\(shouldStayAtEnd)")
    return snapshot
  }

  /// 恢复光标辅助函数：即使业务任务已被取消，仍尽力按已走距离回移至 target。
  public static func restoreCursor(
    host: AIPolishTextHost,
    docID: UUID,
    direction: AIPolishScanDirection,
    expectedText: String,
    targetBefore: String,
    targetAfter: String,
    log: ((String) -> Void)? = nil
  ) async -> Bool {
    guard host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
      return false
    }
    let currentB = host.beforeInput
    let currentA = host.afterInput
    if expectedText.isEmpty {
      return currentB == targetBefore && currentA == targetAfter
    }

    var returner = AIPolishCursorReturner(
      direction: direction,
      expectedText: expectedText,
      currentBefore: currentB,
      currentAfter: currentA,
      targetBefore: targetBefore,
      targetAfter: targetAfter)
    let deadline = Date().addingTimeInterval(AIPolishFullTextCaptureConfig.phaseTimeout)
    let sign = direction == .left ? -1 : 1

    while returner.shouldContinue {
      guard host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
        return false
      }
      if Date() >= deadline {
        log?("[ft-restore] timeout remaining=\(returner.remaining)")
        return false
      }
      let req = returner.nextRequestedOffset
      let oldB = returner.lastBefore
      let oldA = returner.lastAfter
      host.adjustCursor(by: sign * req)
      let changed = await host.waitForChange(
        fromBefore: oldB,
        fromAfter: oldA,
        stepTimeout: AIPolishFullTextCaptureConfig.stepTimeout,
        deadline: deadline)
      guard host.documentID == docID, (host.selectedText?.isEmpty ?? true) else {
        return false
      }
      if !changed {
        log?("[ft-restore] stuck remaining=\(returner.remaining)")
        return false
      }
      let res = returner.applyStep(newBefore: host.beforeInput, newAfter: host.afterInput, requested: req)
      log?("[ft-restore step=\(returner.steps)] req=\(sign * req) res=\(res) restored=\(returner.restored)/\(returner.totalDistance)")
      if returner.failure != nil {
        log?("[ft-restore-fail] reason=\(returner.lastFailureReason ?? "none")")
        return false
      }
    }
    return returner.isRestored
  }

  /// 安全替换判定（纯函数，无副作用）：
  /// 必须同文档、无选区、重捕获全文与原润色文本逐字全等、停在文末且右侧上下文为空。
  public static func canCommitFullTextReplacement(
    originalFullText: String,
    recaptured: AIPolishFullTextSnapshot,
    currentDocumentID: UUID,
    expectedDocumentID: UUID,
    currentSelection: String?,
    currentAfterInput: String
  ) -> Bool {
    guard currentDocumentID == expectedDocumentID,
          currentSelection?.isEmpty ?? true,
          !originalFullText.isEmpty,
          recaptured.endedAtDocumentEnd,
          currentAfterInput.isEmpty,
          recaptured.fullText == originalFullText
    else { return false }
    return true
  }

  /// 替换前重捕获结果。
  public enum ReplacePreparation: Equatable {
    /// 校验全等且当前光标已安全停在文末，调用方可在同一同步临界区内删除并插入。
    case readyToReplace(recaptured: AIPolishFullTextSnapshot)
    /// 原文已变化或条件不满足，已尽量将光标恢复至原位，绝不修改正文。
    case abortedTextChanged(cursorRestored: Bool)
  }

  /// 替换前完整校验流程：重捕获全文（停在文末）-> 与 originalFullText 逐字全等校验；
  /// 若不一致则把光标从文末恢复回 P0，绝不删除/插入任何字符。
  public static func verifyAndPrepareReplace(
    host: AIPolishTextHost,
    originalFullText: String,
    expectedDocumentID: UUID,
    maxCharacters: Int = AIPolishFullTextCaptureConfig.maxCharacters,
    log: ((String) -> Void)? = nil
  ) async throws -> ReplacePreparation {
    let recaptured = try await captureFullText(
      host: host,
      maxCharacters: maxCharacters,
      stayAtEndForReplace: true,
      expectedDocumentID: expectedDocumentID,
      log: log)

    let ok = canCommitFullTextReplacement(
      originalFullText: originalFullText,
      recaptured: recaptured,
      currentDocumentID: host.documentID,
      expectedDocumentID: expectedDocumentID,
      currentSelection: host.selectedText,
      currentAfterInput: host.afterInput)
    if ok {
      return .readyToReplace(recaptured: recaptured)
    }

    // 校验未通过：若停在了文末且右侧原本有内容，先尽量回移光标到原位 P0。
    var cursorRestored = true
    if recaptured.endedAtDocumentEnd && !recaptured.afterText.isEmpty {
      cursorRestored = await restoreCursor(
        host: host,
        docID: expectedDocumentID,
        direction: .left,
        expectedText: recaptured.afterText,
        targetBefore: recaptured.originBefore,
        targetAfter: recaptured.originAfter,
        log: log)
    }
    log?("[ft-replace-abort] matched=\(recaptured.fullText == originalFullText) cursorRestored=\(cursorRestored)")
    return .abortedTextChanged(cursorRestored: cursorRestored)
  }
}
