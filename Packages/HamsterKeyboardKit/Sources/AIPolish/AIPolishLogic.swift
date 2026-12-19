//
//  AIPolishLogic.swift
//  HamsterKeyboardKit
//
//  3.2.43: AI 润色的纯逻辑（无 UI、无网络，单测直接覆盖）。
//  - 启用判定：可见字符数（光标前 + 光标后）> 10、完全访问已开、
//    已填合法 https 地址、且当前处于 idle（非请求中/非结果态）。
//  - 3.2.45: 有选区时优先润色选区（按选区长度判定 > 10），无选区沿用全文判定。
//  - 状态机：idle → requesting(original, target) → result(original, polished, target)
//    「重新润色」从 result 回到 requesting 且始终重发 original；
//    「替换」前必须校验：全文模式比对当前光标前文，选区模式比对当前选区，均须与 original 完全一致。
//

import Foundation

/// 3.2.45: 润色对象。选区模式只认 selectedText，全文模式沿用光标前后取文。
public enum AIPolishTarget: Equatable {
  case selection
  case full
}

public enum AIPolishPhase: Equatable {
  case idle
  case requesting(original: String, target: AIPolishTarget)
  case result(original: String, polished: String, target: AIPolishTarget)
  /// 3.2.46: 失败态——面板保留并显示具体失败原因，提供「取消」返回输入法。
  case failed(reason: String)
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
  /// 3.2.45: 选区长度的上限也复用此值，超过时明确拒绝、不截断。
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

  /// 3.2.45: 有选区时按选区长度判定（> 10）；无选区沿用全文长度判定。
  public static func isEligibleText(before: String?, after: String?, selectedText: String?) -> Bool {
    let selection = selectedText ?? ""
    if !selection.isEmpty {
      return selection.count > minimumVisibleCharacters
    }
    return isEligibleText(before: before, after: after)
  }

  /// 3.2.45: 选区上限判定（按 Character 计）：超过上限直接拒绝，不截断。
  public static func isSelectionWithinLimit(_ selectedText: String) -> Bool {
    selectedText.count <= maximumContextLength
  }

  /// 3.2.45: 润色目标选择：有选区优先选区，否则全文。
  public static func target(forSelectedText selectedText: String?) -> AIPolishTarget {
    (selectedText ?? "").isEmpty ? .full : .selection
  }

  public static func isEnabled(
    hasFullAccess: Bool,
    url: URL?,
    before: String?,
    after: String?,
    selectedText: String? = nil,
    phase: AIPolishPhase = .idle
  ) -> Bool {
    guard hasFullAccess, url != nil, phase == .idle else { return false }
    return isEligibleText(before: before, after: after, selectedText: selectedText)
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

  /// 3.2.46: 失败态（面板显示原因 + 取消）。
  public var isShowingFailure: Bool {
    if case .failed = phase { return true }
    return false
  }

  /// 3.2.46: 失败态的具体原因文案。
  public var failureReason: String? {
    guard case .failed(let reason) = phase else { return nil }
    return reason
  }

  /// 3.2.45: 结果态对应的润色对象（非结果态为 nil）。
  public var resultTarget: AIPolishTarget? {
    guard case .result(_, _, let target) = phase else { return nil }
    return target
  }

  public var resultPair: AIPolishReplacement? {
    guard case .result(let original, let polished, _) = phase else { return nil }
    return AIPolishReplacement(original: original, polished: polished)
  }

  /// idle → requesting(original, target)。空原文拒绝。
  @discardableResult
  public mutating func beginRequest(original: String, target: AIPolishTarget = .full) -> Bool {
    guard phase == .idle, !original.isEmpty else { return false }
    phase = .requesting(original: original, target: target)
    return true
  }

  /// requesting → result(original, polished, target)。结果去首尾空白，空结果拒绝。
  @discardableResult
  public mutating func receiveResult(polished: String) -> Bool {
    guard case .requesting(let original, let target) = phase else { return false }
    let trimmed = polished.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    phase = .result(original: original, polished: trimmed, target: target)
    return true
  }

  /// requesting → failed(reason)（3.2.46：失败后面板保留具体原因，等用户点取消）。
  @discardableResult
  public mutating func fail(reason: String = "润色失败，请稍后再试") -> Bool {
    guard case .requesting = phase else { return false }
    phase = .failed(reason: reason)
    return true
  }

  /// 3.2.46: 任意阶段 → failed(reason)。用于本地预检失败（地址、选区超限等）
  /// 也走同一个「失败原因 + 取消」面板。
  @discardableResult
  public mutating func presentFailure(reason: String) -> Bool {
    phase = .failed(reason: reason)
    return true
  }

  /// 任意非 idle → idle。
  @discardableResult
  public mutating func cancel() -> Bool {
    guard phase != .idle else { return false }
    phase = .idle
    return true
  }

  /// result → requesting(original, target)，返回要重发的原文（不是润色结果）。
  public mutating func retry() -> String? {
    guard case .result(let original, _, let target) = phase else { return nil }
    phase = .requesting(original: original, target: target)
    return original
  }

  /// 全文模式结果态下校验原文：当前光标前文必须与发送时完全一致。
  /// 选区模式一律返回 nil，不得走全文校验。
  public func replacement(currentBeforeInput: String?) -> AIPolishReplacement? {
    guard case .result(let original, let polished, let target) = phase, target == .full else { return nil }
    guard let current = currentBeforeInput, current == original else { return nil }
    return AIPolishReplacement(original: original, polished: polished)
  }

  /// 3.2.45: 选区模式结果态下校验选区：重读的选区必须非空且与发送时原文完全一致。
  /// 选区被清空（nil/空串）或变化都返回 nil；全文模式一律返回 nil。
  public func replacement(currentSelection: String?) -> AIPolishReplacement? {
    guard case .result(let original, let polished, let target) = phase, target == .selection else { return nil }
    guard let current = currentSelection, !current.isEmpty, current == original else { return nil }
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

  /// 3.2.49: earlier 末尾与 captured 开头的最长重叠长度（按 Character）。
  private static func overlapLength(earlier: String, captured: String) -> Int {
    let earlierChars = Array(earlier)
    let capturedChars = Array(captured)
    let maxOverlap = min(earlierChars.count, capturedChars.count)
    guard maxOverlap > 0 else { return 0 }
    for length in stride(from: maxOverlap, through: 1, by: -1) {
      if Array(earlierChars.suffix(length)) == Array(capturedChars.prefix(length)) {
        return length
      }
    }
    return 0
  }

  /// 接收在新光标位置读到的 earlier；空串视为已到文档开头/无进展。
  @discardableResult
  public mutating func acceptEarlierContext(_ earlier: String) -> Bool {
    acceptEarlierContext(earlier, bridgingGap: "")
  }

  /// 3.2.46: 句界/段界恢复用。宿主在句界处把前文截断成空串时，向左 1 格越过边界，
  /// 用 documentContextAfterInput 里补回的 gap（跨过的那几个字符）把更早前文与已取文本接起来。
  /// 3.2.49: 拼接前裁掉 earlier 末尾与 captured 开头的重叠，宿主只左移部分距离时不再反复拼入同一段。
  @discardableResult
  public mutating func acceptEarlierContext(_ earlier: String, bridgingGap gap: String) -> Bool {
    guard !earlier.isEmpty else { return false }
    let overlap = Self.overlapLength(earlier: earlier, captured: captured)
    let trimmedEarlier = overlap > 0 ? String(earlier.dropLast(overlap)) : earlier
    captured = AIPolishLogic.suffixLimited(trimmedEarlier + gap + captured, maxLength: maxLength)
    chunk = earlier
    return true
  }

  /// 3.2.49: 仅当 after 以「gap + chunk」为精确前缀时返回 gap；找不到完整 chunk 返回 nil。
  func exactGapBeforeChunk(in after: String) -> String? {
    guard !chunk.isEmpty else { return nil }
    let afterChars = Array(after)
    let chunkChars = Array(chunk)
    guard afterChars.count >= chunkChars.count else { return nil }
    for start in 0...(afterChars.count - chunkChars.count) {
      guard Array(afterChars[start..<(start + chunkChars.count)]) == chunkChars else { continue }
      let gap = String(afterChars[0..<start])
      guard after.hasPrefix(gap + chunk) else { return nil }
      return gap
    }
    return nil
  }

  /// 3.2.46: 从新光标位置的 after 里取出「新光标与旧 chunk 之间」的 gap。
  /// 宿主把光标落在句号前、或跨句界时 before 可能只给到句号前，after 开头会带上
  /// 被跨过的标点；把它插回 earlier 与 captured 之间，避免丢字。
  public func gapBeforeChunk(in after: String) -> String {
    exactGapBeforeChunk(in: after) ?? ""
  }

  /// 把光标移回原位置的右移量。
  public var restoreOffset: Int { movedCharacters }
}

/// 3.2.46: 向左分段取文驱动器（可注入环境，单测用假宿主/假时钟驱动，不依赖 UIKit）。
///
/// 根因修复要点：
/// 1. 宿主对 adjustTextPosition 的响应是异步的：每步移动后同时订阅 selectionDidChange
///    回调并轮询兜底，等到 documentContextBeforeInput / documentContextAfterInput 真的
///    变化再读下一段，而不是固定 80ms 就放弃。
/// 2. 有的宿主在句界/段界把 documentContextBeforeInput 截断成空串：移动生效但新前文为空时，
///    再向左探 1 格，用 documentContextAfterInput 里补回跨过的 gap 字符后继续拼接。
/// 3. 每步有超时、整趟有总超时；结束（成功/超时/取消）都按实际生效的向左移动量把光标
///    移回原位，并回报 cursorRestored 供调用方决定是否继续发请求/替换。
public final class AIPolishBackwardCaptureDriver {
  public struct Environment {
    public var readBefore: () -> String?
    public var readAfter: () -> String?
    public var adjust: (Int) -> Void
    public var observeSelectionChange: (@escaping () -> Void) -> () -> Void
    public var scheduleAfter: (TimeInterval, @escaping () -> Void) -> Void
    public var now: () -> TimeInterval

    public init(
      readBefore: @escaping () -> String?,
      readAfter: @escaping () -> String?,
      adjust: @escaping (Int) -> Void,
      observeSelectionChange: @escaping (@escaping () -> Void) -> () -> Void,
      scheduleAfter: @escaping (TimeInterval, @escaping () -> Void) -> Void,
      now: @escaping () -> TimeInterval
    ) {
      self.readBefore = readBefore
      self.readAfter = readAfter
      self.adjust = adjust
      self.observeSelectionChange = observeSelectionChange
      self.scheduleAfter = scheduleAfter
      self.now = now
    }
  }

  public struct Options {
    public var maxLength: Int
    public var maxBackwardSteps: Int
    public var maxBoundaryProbes: Int
    public var pollInterval: TimeInterval
    public var stepTimeout: TimeInterval
    public var restoreTimeout: TimeInterval
    public var totalTimeout: TimeInterval
    /// 3.2.48: 回移时单次 adjustTextPosition 的最大步长。宿主可能对单次正向移动
    /// 有上限或在句界停住，大步一次移回会被截断；分步走并逐步等回调确认。
    public var maxRestoreStep: Int
    /// 3.2.48: 每一步回移发出的可观测回调（步长），供日志/单测确认确实是分步回移。
    public var onRestoreStep: ((Int) -> Void)?

    public init(
      maxLength: Int = AIPolishLogic.maximumContextLength,
      maxBackwardSteps: Int = AIPolishLogic.maximumBackwardCaptureSteps,
      maxBoundaryProbes: Int = 8,
      pollInterval: TimeInterval = 0.02,
      stepTimeout: TimeInterval = 0.5,
      restoreTimeout: TimeInterval = 2.0,
      totalTimeout: TimeInterval = 5.0,
      maxRestoreStep: Int = 4,
      onRestoreStep: ((Int) -> Void)? = nil
    ) {
      self.maxLength = maxLength
      self.maxBackwardSteps = maxBackwardSteps
      self.maxBoundaryProbes = maxBoundaryProbes
      self.pollInterval = pollInterval
      self.stepTimeout = stepTimeout
      self.restoreTimeout = restoreTimeout
      self.totalTimeout = totalTimeout
      self.maxRestoreStep = maxRestoreStep
      self.onRestoreStep = onRestoreStep
    }
  }

  public struct Result: Equatable {
    public let captured: String
    public let restoreOffset: Int
    public let cursorRestored: Bool
    /// 3.2.46: 是否因宿主不响应/超时而提前中止（此时 captured 可能不完整，调用方应提示失败而不是拿残段去润色）。
    public let captureIncomplete: Bool

    public init(captured: String, restoreOffset: Int, cursorRestored: Bool, captureIncomplete: Bool = false) {
      self.captured = captured
      self.restoreOffset = restoreOffset
      self.cursorRestored = cursorRestored
      self.captureIncomplete = captureIncomplete
    }
  }

  private let environment: Environment
  private let options: Options
  private let initialBefore: String
  private let initialAfter: String
  private var state: AIPolishBackwardCaptureState
  private var movedCharacters = 0
  /// 3.2.48: 按发生顺序记录每一步已确认生效的向左移动量，回移时按逆序分步走。
  private var appliedLeftMoves: [Int] = []
  /// 已发出但宿主尚未确认生效的向左移动量（取消/超时时用来对齐回移量）。
  private var pendingMoveOffset = 0
  private var steps = 0
  private var boundaryProbes = 0
  private var finished = false
  private var completion: ((Result) -> Void)?
  private var deadline: TimeInterval = 0
  private var waitToken = 0
  private var waitCleanup: (() -> Void)?

  public init(environment: Environment, options: Options = Options()) {
    self.environment = environment
    self.options = options
    let before = environment.readBefore() ?? ""
    self.initialBefore = before
    self.initialAfter = environment.readAfter() ?? ""
    self.state = AIPolishBackwardCaptureState(initialBefore: before, maxLength: options.maxLength)
  }

  public func start(completion: @escaping (Result) -> Void) {
    guard !finished else { return }
    self.completion = completion
    deadline = environment.now() + options.totalTimeout
    guard state.nextBackwardOffset != nil else {
      completeWithoutMoving()
      return
    }
    probeNext()
  }

  /// 取消：停止等待并把光标移回原位，不再回调 completion。
  /// 若有一笔 adjust 已发出但宿主还没确认，先等它落定（或超时）再把已生效的
  /// 移动量一并移回，避免回移量算少/算多导致光标错位。
  public func cancel() {
    guard !finished else { return }
    finished = true
    waitToken += 1
    waitCleanup?()
    waitCleanup = nil
    completion = nil
    let pending = pendingMoveOffset
    pendingMoveOffset = 0
    guard pending > 0 else {
      guard movedCharacters > 0 else { return }
      restoreCursor { _ in }
      return
    }
    let beforeSnapshot = environment.readBefore() ?? ""
    let afterSnapshot = environment.readAfter() ?? ""
    waitForChange(
      timeout: options.stepTimeout,
      condition: { [weak self] in
        guard let self else { return false }
        return (self.environment.readBefore() ?? "") != beforeSnapshot ||
          (self.environment.readAfter() ?? "") != afterSnapshot
      }
    ) { changed in
      // 强引用 self，保证取消后驱动器活到把回移指令发出去。
      if changed, pending > 0 {
        let oldChunk = beforeSnapshot.isEmpty ? self.state.chunk : beforeSnapshot
        let actualMove = self.confirmedLeftDisplacement(
          previousChunk: oldChunk,
          newBefore: self.environment.readBefore() ?? "",
          newAfter: self.environment.readAfter() ?? "",
          requested: pending)
        if actualMove > 0 {
          self.movedCharacters += actualMove
          self.appliedLeftMoves.append(actualMove)
        }
      }
      if self.movedCharacters > 0 {
        self.restoreCursor { _ in }
      }
    }
  }

  // MARK: - 探测

  private func completeWithoutMoving() {
    guard !finished else { return }
    finished = true
    let result = Result(captured: state.captured, restoreOffset: 0, cursorRestored: true, captureIncomplete: false)
    let callback = completion
    completion = nil
    callback?(result)
  }

  /// 3.2.49: 根据宿主实际返回的前文/后文确认本次向左移动真正生效的字符数。
  private func confirmedLeftDisplacement(
    previousChunk: String,
    newBefore: String,
    newAfter: String,
    requested: Int
  ) -> Int {
    guard requested > 0 else { return 0 }
    if !newBefore.isEmpty {
      if previousChunk.hasPrefix(newBefore) {
        let moved = previousChunk.count - newBefore.count
        if moved > 0 { return min(moved, requested) }
      }
      return requested
    }
    // 新前文为空：可能到文档开头或宿主在句界截断。用旧 chunk 末尾与新 after 开头的
    // 重叠（即新光标到旧光标之间的字符）确认实际位移；对不上再按请求量兜底。
    let oldChars = Array(previousChunk)
    let afterChars = Array(newAfter)
    let maxOverlap = min(min(oldChars.count, afterChars.count), requested)
    guard maxOverlap > 0 else { return requested }
    for length in stride(from: maxOverlap, through: 1, by: -1) {
      if Array(oldChars.suffix(length)) == Array(afterChars.prefix(length)) {
        return length
      }
    }
    return requested
  }

  private func probeNext() {
    guard !finished else { return }
    if environment.now() >= deadline {
      finish(incomplete: true)
      return
    }
    guard steps < options.maxBackwardSteps, let offset = state.nextBackwardOffset else {
      finish()
      return
    }
    let beforeSnapshot = environment.readBefore() ?? ""
    guard beforeSnapshot == state.chunk else {
      finish(incomplete: true)
      return
    }
    pendingMoveOffset = offset
    environment.adjust(-offset)
    steps += 1
    let remaining = max(0, deadline - environment.now())
    let timeout = min(options.stepTimeout, remaining)
    // 3.2.46 根因修复：宿主先更新 after、后更新 before 时，不能一看到 after 变化
    // 就立刻读 before（会读到旧前文并提前收工）；这里必须等到 before 真变了。
    waitForChange(timeout: timeout, condition: { [weak self] in
      (self?.environment.readBefore() ?? "") != beforeSnapshot
    }) { [weak self] changed in
      guard let self, !self.finished else { return }
      guard changed else {
        self.pendingMoveOffset = 0
        self.finish(incomplete: true)
        return
      }
      self.pendingMoveOffset = 0
      let oldChunk = self.state.chunk
      let newBefore = self.environment.readBefore() ?? ""
      let newAfter = self.environment.readAfter() ?? ""
      let actualMove = self.confirmedLeftDisplacement(
        previousChunk: oldChunk,
        newBefore: newBefore,
        newAfter: newAfter,
        requested: offset)
      if actualMove > 0 {
        self.movedCharacters += actualMove
        self.appliedLeftMoves.append(actualMove)
      }
      if newBefore.isEmpty {
        self.boundaryProbes = 0
        self.recoverFromBoundary(before: newBefore, after: newAfter)
        return
      }
      guard newBefore != oldChunk else {
        self.finish(incomplete: true)
        return
      }
      let gap: String
      if oldChunk.hasPrefix(newBefore) {
        // 新光标仍在旧可见块内，没有跨过 gap；避免 after 中的重复文本被误判成 gap。
        gap = ""
      } else {
        gap = self.state.gapBeforeChunk(in: newAfter)
      }
      guard self.state.acceptEarlierContext(newBefore, bridgingGap: gap) else {
        self.finish(incomplete: true)
        return
      }
      self.probeNext()
    }
  }

  /// 宿主在句界/段界返回空前文时：向左探 1 格，从 after 里补回跨过的 gap 字符后继续。
  private func recoverFromBoundary(before: String, after: String) {
    guard !finished else { return }
    if environment.now() >= deadline {
      finish(incomplete: true)
      return
    }
    guard boundaryProbes < options.maxBoundaryProbes else {
      finish(incomplete: true)
      return
    }
    let beforeSnapshot = before
    let afterSnapshot = after
    pendingMoveOffset = 1
    environment.adjust(-1)
    boundaryProbes += 1
    let remaining = max(0, deadline - environment.now())
    let timeout = min(options.stepTimeout, remaining)
    // 这里要等 before 真的从空串变成更早的前文；只等 after 变会读到滞后的空 before。
    waitForChange(timeout: timeout, condition: { [weak self] in
      (self?.environment.readBefore() ?? "") != beforeSnapshot
    }) { [weak self] changed in
      guard let self, !self.finished else { return }
      let currentAfter = self.environment.readAfter() ?? ""
      self.pendingMoveOffset = 0
      guard changed else {
        if currentAfter != afterSnapshot {
          // 移动已生效（after 变了），但宿主在这一格仍只给空前文：计入回移量继续向左探。
          self.movedCharacters += 1
          self.appliedLeftMoves.append(1)
          if self.boundaryProbes < self.options.maxBoundaryProbes,
             self.environment.now() < self.deadline {
            self.recoverFromBoundary(before: "", after: currentAfter)
          } else {
            self.finish(incomplete: true)
          }
        } else {
          // before/after 都没变：这次 -1 没生效，多半已到文档开头，captured 是完整的。
          self.finish(incomplete: false)
        }
        return
      }
      self.movedCharacters += 1
      self.appliedLeftMoves.append(1)
      let newBefore = self.environment.readBefore() ?? ""
      let gap: String
      if let exactGap = self.state.exactGapBeforeChunk(in: currentAfter) {
        gap = exactGap
      } else {
        // 3.2.46 修复：有的宿主 documentContextAfterInput 也只给到下一个句号（含），
        // after 里根本不含旧 chunk（例如光标前是「。」，after 只有「。」）。
        // 此时自句界起已向左探过 boundaryProbes 格，跨过的 gap 就是这 k 个字符，
        // 直接取 after 的前缀；3.2.49 校验它必须是 after 的精确前缀。
        let skipped = String(currentAfter.prefix(self.boundaryProbes))
        gap = currentAfter.hasPrefix(skipped) ? skipped : ""
      }
      guard self.state.acceptEarlierContext(newBefore, bridgingGap: gap) else {
        self.finish(incomplete: true)
        return
      }
      self.boundaryProbes = 0
      self.probeNext()
    }
  }

  // MARK: - 回移

  private func finish(incomplete: Bool = false) {
    guard !finished else { return }
    finished = true
    waitToken += 1
    waitCleanup?()
    waitCleanup = nil
    let offset = movedCharacters
    let callback = completion
    completion = nil
    guard offset > 0 else {
      callback?(Result(
        captured: state.captured,
        restoreOffset: 0,
        cursorRestored: true,
        captureIncomplete: incomplete))
      return
    }
    restoreCursor { [weak self] restored in
      guard let self else { return }
      callback?(Result(
        captured: self.state.captured,
        restoreOffset: offset,
        cursorRestored: restored,
        captureIncomplete: incomplete))
    }
  }

  /// 3.2.47: 句界/段界标点。用于判断宿主截断前文/后文时是否落在可见块边界，
  /// 避免把「只剩一个句号」之类的巧合后缀误判成已回到原位。
  private static let restoreBlockBoundaries: Set<Character> = ["。", "！", "？", ".", "!", "?", "\n", "\r", "；", ";", "…"]

  /// 3.2.47: 回移后宿主给出的前文是否与初始可见块一致（宽容判定）。
  /// 真机宿主可能只给最后一句、或在光标移动后改变截断粒度：
  /// - 完全一致：通过；
  /// - 宿主多给了更早前文（当前以初始前文结尾）：通过；
  /// - 宿主截短成初始前文的后缀且截断处是句界/段界：通过。
  static func visibleBeforeMatchesRestored(_ current: String, initial: String) -> Bool {
    if current == initial { return true }
    if initial.isEmpty { return current.isEmpty }
    if current.hasSuffix(initial) { return true }
    if initial.hasSuffix(current), !current.isEmpty {
      let dropped = initial.prefix(initial.count - current.count)
      if let last = dropped.last, restoreBlockBoundaries.contains(last) { return true }
    }
    return false
  }

  /// 3.2.47: 回移后宿主给出的后文是否与初始可见块一致（宽容判定）。
  /// 真机宿主常把 after 截断到下一句（含句号），也可能返回比初始更多的后文：
  /// - 完全一致：通过；
  /// - 当前以初始后文开头（宿主多给了更远后文）：通过；
  /// - 当前是初始后文的前缀且截断处是句界/段界：通过。
  static func visibleAfterMatchesRestored(_ current: String, initial: String) -> Bool {
    if current == initial { return true }
    if initial.isEmpty { return current.isEmpty }
    if current.hasPrefix(initial) { return true }
    if initial.hasPrefix(current), !current.isEmpty {
      let dropped = initial.dropFirst(current.count)
      if let last = current.last, restoreBlockBoundaries.contains(last) { return true }
      if let first = dropped.first, restoreBlockBoundaries.contains(first) { return true }
    }
    return false
  }

  /// 3.2.48: 回移改为分步进行，每步等宿主回调确认 before 变化后再走下一步。
  /// 宿主对单次 adjustTextPosition 可能有上限或在句界停住，一次大步回移会被
  /// 截断在「第一句话句号后」；按取文时记录的移动量逆序拆成小步，直到 before
  /// 回到初始可见块、且 after 也确认，才回报 cursorRestored = true。
  private func restoreCursor(completion: @escaping (Bool) -> Void) {
    let totalOffset = movedCharacters
    guard totalOffset > 0 else {
      completion(true)
      return
    }
    let maxStep = max(1, options.maxRestoreStep)
    var steps: [Int] = []
    var recordedTotal = 0
    for move in appliedLeftMoves.reversed() where move > 0 {
      var remaining = move
      while remaining > 0 {
        let step = min(remaining, maxStep)
        steps.append(step)
        remaining -= step
      }
      recordedTotal += move
    }
    if recordedTotal != totalOffset {
      // 兜底：正常路径 recordedTotal == totalOffset；若取消/异常导致账不平，
      // 按总移动量重新拆分，保证回移总量不多不少。
      steps = []
      var remaining = totalOffset
      while remaining > 0 {
        let step = min(remaining, maxStep)
        steps.append(step)
        remaining -= step
      }
    }

    let startedAt = environment.now()
    let restoreDeadline = startedAt + options.restoreTimeout
    var queueIndex = 0
    var catchUpRemaining = totalOffset
    var settled = false

    func settle(_ restored: Bool) {
      guard !settled else { return }
      settled = true
      self.waitToken += 1
      self.waitCleanup?()
      self.waitCleanup = nil
      completion(restored)
    }

    func restoredNow() -> Bool {
      let before = self.environment.readBefore() ?? ""
      let after = self.environment.readAfter() ?? ""
      if before == self.initialBefore && after == self.initialAfter { return true }
      let beforeOK = Self.visibleBeforeMatchesRestored(before, initial: self.initialBefore)
      let afterOK = Self.visibleAfterMatchesRestored(after, initial: self.initialAfter)
      // 3.2.48: b57 的「before 宽容匹配就放行」已撤掉；必须前后文都确认，
      // 防止回移只走到某句句号后、before 恰好是初始块后缀时被误判成功。
      return beforeOK && afterOK
    }

    func beforeReachedInitialBlock() -> Bool {
      let before = self.environment.readBefore() ?? ""
      return Self.visibleBeforeMatchesRestored(before, initial: self.initialBefore)
    }

    func waitForAfterConfirmation() {
      guard !settled else { return }
      if restoredNow() {
        settle(true)
        return
      }
      let remaining = restoreDeadline - self.environment.now()
      guard remaining > 0 else {
        settle(false)
        return
      }
      waitForChange(
        timeout: min(options.stepTimeout, remaining),
        condition: { [weak self] in
          guard let self else { return false }
          return self.restoredNowInRestore()
        }
      ) { [weak self] changed in
        guard let self, !settled else { return }
        if changed {
          settle(true)
        } else if self.environment.now() >= restoreDeadline {
          settle(false)
        } else {
          waitForAfterConfirmation()
        }
      }
    }

    func runNextStep() {
      guard !settled else { return }
      if self.environment.now() >= restoreDeadline {
        settle(false)
        return
      }
      let step: Int
      if queueIndex < steps.count {
        step = steps[queueIndex]
        queueIndex += 1
      } else {
        guard catchUpRemaining > 0 else {
          settle(false)
          return
        }
        step = 1
        catchUpRemaining -= 1
      }
      let beforeSnapshot = self.environment.readBefore() ?? ""
      self.options.onRestoreStep?(step)
      self.environment.adjust(step)
      let remaining = max(0, restoreDeadline - self.environment.now())
      let timeout = min(options.stepTimeout, remaining)
      waitForChange(
        timeout: timeout,
        condition: { [weak self] in
          guard let self else { return false }
          return (self.environment.readBefore() ?? "") != beforeSnapshot
        }
      ) { [weak self] changed in
        guard let self, !settled else { return }
        guard changed else {
          // 单次大步被宿主忽略：拆成更小的步重试（总请求量不变，不会越过原位）。
          if step > 1 {
            let first = step / 2
            let second = step - first
            steps.insert(contentsOf: [first, second], at: queueIndex)
            runNextStep()
          } else {
            settle(false)
          }
          return
        }
        if self.restoredNowInRestore() {
          settle(true)
          return
        }
        if beforeReachedInitialBlock() {
          // before 已回到初始可见块，但 after 可能还没刷新；停下不再右移，
          // 等 after 确认（避免继续走过头）。
          waitForAfterConfirmation()
          return
        }
        runNextStep()
      }
    }

    runNextStep()
  }

  /// 供 restoreCursor 内部嵌套闭包调用的共享判定（与局部 restoredNow 同口径）。
  private func restoredNowInRestore() -> Bool {
    let before = environment.readBefore() ?? ""
    let after = environment.readAfter() ?? ""
    if before == initialBefore && after == initialAfter { return true }
    let beforeOK = Self.visibleBeforeMatchesRestored(before, initial: initialBefore)
    let afterOK = Self.visibleAfterMatchesRestored(after, initial: initialAfter)
    return beforeOK && afterOK
  }

  // MARK: - 等宿主刷新

  private func waitForChange(
    timeout: TimeInterval,
    condition: @escaping () -> Bool,
    completion: @escaping (Bool) -> Void
  ) {
    waitToken += 1
    let token = waitToken
    let startedAt = environment.now()
    var settled = false
    var unsubscribe: (() -> Void)?

    func settle(_ changed: Bool) {
      guard !settled else { return }
      settled = true
      unsubscribe?()
      unsubscribe = nil
      if token == self.waitToken { self.waitCleanup = nil }
      completion(changed)
    }

    func poll() {
      guard !settled, token == self.waitToken else { return }
      if condition() {
        settle(true)
        return
      }
      if self.environment.now() - startedAt >= timeout {
        settle(false)
        return
      }
      self.environment.scheduleAfter(self.options.pollInterval) { poll() }
    }

    self.waitCleanup = {
      settled = true
      unsubscribe?()
      unsubscribe = nil
    }

    unsubscribe = self.environment.observeSelectionChange { [weak self] in
      guard let self, !settled, token == self.waitToken else { return }
      if condition() { settle(true) }
    }
    poll()
  }
}
