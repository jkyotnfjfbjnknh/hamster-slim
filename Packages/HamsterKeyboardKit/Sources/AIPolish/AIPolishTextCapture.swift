//
//  AIPolishTextCapture.swift
//  HamsterKeyboardKit
//
//  AI 润色纯逻辑按句取文（3.2.50/b60）：真机 b57/b58/b59 坐实宿主
//  documentContextBeforeInput/AfterInput 只给光标所在当前句。本版不再假设
//  快照连续，而是：
//  1) 在当前句内小步左移到句首（每次不超过 before 剩余长度）；
//  2) 在句首再左移 1 格跨入上一句，读上一句 before+after 拼整句前插；
//  3) 重复直到句首再左移无变化（文首）或 2000 字/步数上限；
//  4) 取不全一律标记 stopped/未 complete，由控制器报 captureIncomplete。
//  修掉 b57 两处硬伤：oldAfter 为空时 hasSuffix("") 恒真误算位移；
//  newBefore 为空（句首）提前判 complete。
//  本文件只 import Foundation，不碰 UIKit，可在 Linux 下抽文件验证。
//

import Foundation

/// 分段取文失败原因（控制器转成人话提示，不拿残缺文本去润色）。
public enum AIPolishTextCaptureError: Error, Equatable {
  /// 兼容旧名：取文未取全。
  case incomplete
  /// 3.2.49/b59：明确标记「全文未取全」，绝不静默送出残文。
  case captureIncomplete
  case timeout
  case inconsistent
  case cancelled

  public var message: String {
    switch self {
    case .incomplete, .captureIncomplete: return "全文未取全，已停止润色，请重试"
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
  case reachedStart
  case noMovement
  case inconsistent
}

/// 按句取文状态机（纯逻辑）。capturedText 始终是「原光标位置之前、连续到
/// 原光标的已捕获后缀」。宿主快照的 lastBefore+lastAfter 是光标所在当前句：
/// - 句内左移：只推进 totalMoved，不改 capturedText（该句前面已捕获过）；
/// - 句首左移 1 格：进入上一句，newBefore+newAfter 即上一整句，前插到 captured；
/// - 句首左移无变化：确认到文首，isComplete = true。
/// 相邻句共享字/相同字不做事后缀去重，避免误删；句界标点随所在句整体保留。
public struct AIPolishCaptureState {
  /// 硬性步数上限（每步一次 adjustTextPosition 尝试）
  public static let maxSteps = 512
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
  /// 对齐 capturedText.count 前累计得到的移动量。
  /// 仅用于诊断，不参与完整性判定。
  public private(set) var measuredMovedBeforeReconcile: Int?
  public private(set) var steps: Int
  /// 3.2.50/b60：是否已确认到达文首（句首再左移快照无变化）。
  public private(set) var reachedStart: Bool
  /// 3.2.50/b60：逐句拼接是否一致（任何 .inconsistent 都会置 false）。
  public private(set) var concatenationConsistent: Bool
  public private(set) var stoppedByStepLimit: Bool
  public private(set) var stoppedByCharacterLimit: Bool
  public private(set) var stoppedByStuck: Bool
  public private(set) var stoppedByInconsistent: Bool
  public private(set) var lastBefore: String
  public private(set) var lastAfter: String

  /// 3.2.50/b60：完整性只看「已到文首 + 逐句拼接一致」，不再受 moved 数字影响。
  public var isComplete: Bool {
    reachedStart && concatenationConsistent
  }

  /// 当前句完整文本（宿主快照 before+after）。
  public var currentSentence: String { lastBefore + lastAfter }
  /// 是否在句首（宿主 before 为空）。注意：句首不等于文首，还要再左移确认。
  public var isAtSentenceStart: Bool { lastBefore.isEmpty }

  /// 未取全（被任何上限/异常截停，或明确不一致）。已到文首且拼接一致时绝不因 moved 判截断。
  public var isTruncated: Bool {
    if !concatenationConsistent { return true }
    if reachedStart { return false }
    return stoppedByStepLimit || stoppedByCharacterLimit || stoppedByStuck || stoppedByInconsistent
  }

  /// 是否还应继续左移取文。
  public var shouldContinue: Bool {
    guard !isComplete,
          !stoppedByStepLimit,
          !stoppedByCharacterLimit,
          !stoppedByStuck,
          !stoppedByInconsistent
    else { return false }
    guard steps < Self.maxSteps else { return false }
    return capturedText.count <= Self.maxCharacters
  }

  public init(before: String, after: String) {
    capturedText = before
    totalMoved = 0
    measuredMovedBeforeReconcile = nil
    steps = 0
    // 3.2.49/b59：句首 before 为空不等于文首（前面可能还有句子），
    // 必须由循环再左移一次确认文首后才置 complete。
    reachedStart = false
    concatenationConsistent = true
    stoppedByStepLimit = false
    stoppedByCharacterLimit = before.count > Self.maxCharacters
    stoppedByStuck = false
    stoppedByInconsistent = false
    lastBefore = before
    lastAfter = after
  }

  /// 句首探测无位移/等待超时时由控制器调用：确认到达文首。
  public mutating func markReachedStart() {
    markReachedStartAndReconcileMoved()
  }

  /// 3.2.50/b60：到文首后，原光标到文首的真实左移距离就是已捕获文本长度。
  /// 逐句累计若因请求封顶/宿主快照有偏差，在此对齐 moved 与 capturedLen；
  /// 完整性仍只看 reachedStart + 拼接一致，不拿 moved 做判定。
  private mutating func markReachedStartAndReconcileMoved() {
    reachedStart = true

    if measuredMovedBeforeReconcile == nil {
      measuredMovedBeforeReconcile = totalMoved
    }

    if concatenationConsistent {
      totalMoved = capturedText.count
    }
  }

  /// 应用一次左移后的宿主快照。requestedLeftOffset 为本次请求左移格数（正数）。
  @discardableResult
  public mutating func applyStep(
    newBefore: String,
    newAfter: String,
    requestedLeftOffset: Int
  ) -> AIPolishCaptureStepOutcome {
    guard shouldContinue else {
      if !isComplete, steps >= Self.maxSteps {
        stoppedByStepLimit = true
      }
      return .noMovement
    }

    guard requestedLeftOffset > 0 else {
      concatenationConsistent = false
      stoppedByInconsistent = true
      return .inconsistent
    }

    let oldBefore = lastBefore
    let oldAfter = lastAfter
    let oldSentence = oldBefore + oldAfter
    let newSentence = newBefore + newAfter

    // 情况 1：上一位置在句首（before 为空），本次请求左移 1 格。
    if oldBefore.isEmpty {
      guard requestedLeftOffset == 1 else {
        concatenationConsistent = false
        stoppedByInconsistent = true
        return .inconsistent
      }
      if newBefore == oldBefore, newAfter == oldAfter {
        // 句首再左移快照不变：到达文首（不是「句首即文首」的提前判全）。
        markReachedStartAndReconcileMoved()
        return .reachedStart
      }
      // 跨入上一句：newBefore+newAfter 即上一整句，前插。
      // 3.2.50/b60：跨句步真实位移就是请求的 1 格，绝不拿新句 before/after 长度充位移。
      guard !newSentence.isEmpty else {
        concatenationConsistent = false
        stoppedByInconsistent = true
        return .inconsistent
      }
      let real = 1
      capturedText = Self.prepending(newSentence, to: capturedText)
      totalMoved += real
      steps += 1
      lastBefore = newBefore
      lastAfter = newAfter
      checkLimitsAfterUpdate()
      return .advanced(realDisplacement: real)
    }

    // 快照完全没变：句内左移却无位移，明确停下，绝不空转。
    if newBefore == oldBefore, newAfter == oldAfter {
      lastBefore = newBefore
      lastAfter = newAfter
      stoppedByStuck = true
      return .noMovement
    }

    // 情况 2：同一句内左移。oldBefore 应缩短为 newBefore（前缀），
    // newAfter = 被跨过部分 + oldAfter；只累计真实位移，不拼字。
    // 3.2.50/b60：句内步 real = 实测左移量（oldBefore.count - newBefore.count），
    // 再按本次请求量封顶；宿主部分生效时按实测值记，绝不拿整句长度充位移。
    if oldBefore.hasPrefix(newBefore), newBefore.count < oldBefore.count {
      let movedPart = String(oldBefore.dropFirst(newBefore.count))
      if newAfter == movedPart + oldAfter {
        let measured = movedPart.count
        let real = min(max(0, requestedLeftOffset), measured)
        guard real > 0 else {
          concatenationConsistent = false
          stoppedByInconsistent = true
          return .inconsistent
        }
        totalMoved += real
        steps += 1
        lastBefore = newBefore
        lastAfter = newAfter
        checkLimitsAfterUpdate()
        return .advanced(realDisplacement: real)
      }
    }
    // 同一句却既不是前缀缩短也不是 after 一致：真不一致，绝不静默拼残文。
    if newSentence == oldSentence {
      concatenationConsistent = false
      stoppedByInconsistent = true
      return .inconsistent
    }

    // 情况 3：句内请求却跨了句界（宿主一次移动超过请求或句界归属差异）。
    // 被跨过距离 = 旧光标到旧句首(oldBefore.count) + 新句末到新光标(newAfter.count)，
    // 但宿主实际移动量不可能超过本次请求量；3.2.49/b59 起按请求量封顶，
    // 修掉多句快照/句界归属差异时把新句长度充作位移的虚高。
    // 新句整句前插；旧句若在初始句只捕获了 before，不包含 after，避免带入原光标后文本。
    let computed = oldBefore.count + newAfter.count
    let real = min(max(0, requestedLeftOffset), computed)
    guard real > 0, !newSentence.isEmpty else {
      concatenationConsistent = false
      stoppedByInconsistent = true
      return .inconsistent
    }
    capturedText = Self.prepending(newSentence, to: capturedText)
    totalMoved += real
    steps += 1
    lastBefore = newBefore
    lastAfter = newAfter
    checkLimitsAfterUpdate()
    return .advanced(realDisplacement: real)
  }

  /// 前插新句时去掉与已捕获文本的重叠部分。宿主快照并非严格按句：
  /// before 可能含多句、窗口随光标滑动，整句前插会重复拼接
  /// （2026-12-20 真机：379 字正文 captured 涨到 1988 撞上限）。
  /// 取 newSentence 后缀与 captured 前缀的最长重叠，只补非重叠部分。
  static func prepending(_ newSentence: String, to captured: String) -> String {
    if captured.isEmpty { return newSentence }
    if newSentence.hasSuffix(captured) { return newSentence }
    let maxOverlap = min(newSentence.count, captured.count)
    if maxOverlap > 0 {
      for overlap in stride(from: maxOverlap, through: 1, by: -1) {
        if newSentence.suffix(overlap) == captured.prefix(overlap) {
          return String(newSentence.dropLast(overlap)) + captured
        }
      }
    }
    return newSentence + captured
  }

  private mutating func checkLimitsAfterUpdate() {
    if capturedText.count > Self.maxCharacters {
      stoppedByCharacterLimit = true
    }
    if steps >= Self.maxSteps, !isComplete {
      stoppedByStepLimit = true
    }
  }

  // MARK: - 真实位移（静态诊断/兼容接口）

  /// 左移后的真实位移：优先用 after 后缀差 / before 前缀差，句界跳变时
  /// 退回 suffix(oldBefore)==prefix(newAfter) 重叠匹配；绝不直接采信请求量。
  /// 3.2.49/b59 修复：oldAfter 为空时不得走 hasSuffix("") 恒真规则。
  public static func realDisplacement(
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    requestedLeftOffset: Int
  ) -> Int {
    let limit = max(0, requestedLeftOffset)
    guard limit > 0 else { return 0 }

    // 1) 左移 r 格后：newAfter = 被跨过的 r 字 + oldAfter。
    //    仅当 oldAfter 非空时才能用后缀关系推断，否则 hasSuffix("") 恒真误算。
    if !oldAfter.isEmpty, newAfter.hasSuffix(oldAfter) {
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
  /// 3.2.49/b59 修复：避免空串前缀/后缀恒真造成跨句位移误算。
  public static func realRightDisplacement(
    oldBefore: String,
    oldAfter: String,
    newBefore: String,
    newAfter: String,
    requestedRightOffset: Int
  ) -> Int {
    let limit = max(0, requestedRightOffset)
    guard limit > 0 else { return 0 }

    // 1) 同一句内右移：newBefore = oldBefore + 被跨过的 r 字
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
