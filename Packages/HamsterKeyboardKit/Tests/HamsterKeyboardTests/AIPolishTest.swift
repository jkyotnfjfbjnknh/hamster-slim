//
//  AIPolishTest.swift
//
//  3.2.43: 九键 AI 润色最小闭环的可测逻辑测试（不触网，传输层用 stub）。
//  覆盖：启用判定（可见字符数 > 10 / 完全访问 / 合法地址 / 非请求中）、
//  协议编码与响应解析、错误映射、状态机迁移、替换前原文校验、
//  异步请求成功/超时失败/取消流程、九键底行布局与 AI 键样式。
//

import Combine
import Foundation
import HamsterKit
import UIKit
import XCTest

@testable import HamsterKeyboardKit

private final class StubAIPolishTransport: AIPolishTransport {
  var results: [Result<(Data, URLResponse), Error>] = []
  private(set) var requests: [URLRequest] = []

  func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
    requests.append(request)
    guard !results.isEmpty else { throw URLError(.badServerResponse) }
    return try results.removeFirst().get()
  }
}


private final class FakeAIPolishClock {
  private final class Task {
    let id: Int
    let deadline: TimeInterval
    let block: () -> Void

    init(id: Int, deadline: TimeInterval, block: @escaping () -> Void) {
      self.id = id
      self.deadline = deadline
      self.block = block
    }
  }

  var now: TimeInterval = 0
  private var nextID = 0
  private var tasks: [Task] = []

  func schedule(after delay: TimeInterval, block: @escaping () -> Void) {
    nextID += 1
    tasks.append(Task(id: nextID, deadline: now + max(0, delay), block: block))
  }

  func advance(by interval: TimeInterval) {
    let target = now + interval
    while true {
      let due = tasks
        .filter { $0.deadline <= target }
        .sorted { lhs, rhs in
          if lhs.deadline != rhs.deadline { return lhs.deadline < rhs.deadline }
          return lhs.id < rhs.id
        }
      guard let task = due.first else { break }
      tasks.removeAll { $0.id == task.id }
      if task.deadline > now { now = task.deadline }
      task.block()
    }
    if target > now { now = target }
  }
}

/// 3.2.46: 假宿主——模拟只给最后一句/句界截断/异步刷新/不响应移动/不回移等行为。
private final class FakeAIPolishHost {
  var characters: [Character]
  var cursor: Int
  var adjustOffsets: [Int] = []
  var applyDelay: TimeInterval = 0
  var ignoreMoves = false
  var ignorePositiveMoves = false
  /// 3.2.48: 宿主单次正向移动上限（模拟 adjustTextPosition 大步回移被截断）。
  var maxPositiveMove: Int?
  /// 3.2.49: 宿主单次负向移动上限（模拟向左大步取文只生效 1 格）。
  var maxNegativeMove: Int?
  /// 3.2.48: 正向移动遇到句界（句号等）就停住（模拟宿主句界停）。
  var stopPositiveAtSentenceBoundary = false
  /// 3.2.46: 模拟宿主先更新 after、before 晚一拍才刷新（真机可能发生）。
  var beforeLag: TimeInterval = 0
  private var laggedBefore: String?
  private var beforeLagUntil: TimeInterval?
  var clock: FakeAIPolishClock?
  var beforeProvider: (String, Int) -> String
  var afterProvider: (String, Int) -> String
  private var observers: [Int: () -> Void] = [:]
  private var nextObserverID = 0

  init(
    text: String,
    cursor: Int? = nil,
    beforeProvider: @escaping (String, Int) -> String,
    afterProvider: @escaping (String, Int) -> String
  ) {
    let chars = Array(text)
    self.characters = chars
    self.cursor = cursor ?? chars.count
    self.beforeProvider = beforeProvider
    self.afterProvider = afterProvider
  }

  var document: String { String(characters) }
  var before: String {
    if let until = beforeLagUntil, let clock, clock.now < until, let laggedBefore {
      return laggedBefore
    }
    return beforeProvider(document, cursor)
  }
  var after: String { afterProvider(document, cursor) }
  var observerCount: Int { observers.count }

  func adjust(_ offset: Int) {
    adjustOffsets.append(offset)
    if ignoreMoves { return }
    if ignorePositiveMoves, offset > 0 { return }
    if applyDelay > 0, let clock {
      clock.schedule(after: applyDelay) { [weak self] in
        self?.apply(offset)
        self?.notify()
      }
    } else {
      apply(offset)
      notify()
    }
  }

  private func apply(_ offset: Int) {
    let oldBefore = beforeProvider(document, cursor)
    var effective = offset
    if offset < 0 {
      if let cap = maxNegativeMove {
        effective = max(effective, -max(1, cap))
      }
    }
    if offset > 0 {
      if let cap = maxPositiveMove {
        effective = min(effective, max(1, cap))
      }
      if stopPositiveAtSentenceBoundary {
        var distance = 0
        var index = cursor
        while index < characters.count, distance < effective {
          let ch = characters[index]
          distance += 1
          index += 1
          if ch == "。" || ch == "！" || ch == "？" || ch == "." || ch == "!" || ch == "?" || ch == "\n" {
            break
          }
        }
        effective = min(effective, distance)
      }
    }
    cursor = min(max(cursor + effective, 0), characters.count)
    if beforeLag > 0, let clock {
      laggedBefore = oldBefore
      beforeLagUntil = clock.now + beforeLag
      clock.schedule(after: beforeLag) { [weak self] in
        self?.beforeLagUntil = nil
        self?.notify()
      }
    }
  }

  private func notify() {
    let handlers = Array(observers.values)
    handlers.forEach { $0() }
  }

  func observe(_ handler: @escaping () -> Void) -> () -> Void {
    nextObserverID += 1
    let id = nextObserverID
    observers[id] = handler
    return { [weak self] in self?.observers.removeValue(forKey: id) }
  }
}

final class AIPolishTest: XCTestCase {
  private func makeDefaults() -> UserDefaults {
    let suite = "AIPolishTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return defaults
  }

  private func httpResponse(status: Int) -> HTTPURLResponse {
    HTTPURLResponse(
      url: URL(string: "https://example.workers.dev")!,
      statusCode: status,
      httpVersion: nil,
      headerFields: nil
    )!
  }

  private func makeLiquidGlassContext(store: AIPolishStore) -> KeyboardContext {
    let keyboard = KeyboardConfiguration(
      useKeyboardType: "chineseNineGrid",
      liquidGlassStyle: true,
      doubaoStyle: false)
    let context = KeyboardContext(aiPolishStore: store)
    context.hamsterConfiguration = HamsterConfiguration(keyboard: keyboard)
    context.deviceType = .phone
    context.interfaceOrientation = .portrait
    context.screenSize = CGSize(width: 440, height: 956)
    context.setKeyboardType(.chineseNineGrid)
    return context
  }

  // MARK: - 启用判定

  func testVisibleCharacterCountAndEligibility() {
    XCTAssertEqual(AIPolishLogic.visibleCharacterCount(before: nil, after: nil), 0)
    XCTAssertEqual(AIPolishLogic.visibleCharacterCount(before: "12345", after: "67890"), 10)
    XCTAssertFalse(AIPolishLogic.isEligibleText(before: "12345", after: "67890"), "正好 10 个字符不可用")
    XCTAssertTrue(AIPolishLogic.isEligibleText(before: "12345", after: "678901"), "超过 10 个字符才可用")
    XCTAssertFalse(AIPolishLogic.isEligibleText(before: nil, after: "1234567890"))
    // 按 Swift Character（字素簇）计数：一个 emoji 算 1 个字符。
    XCTAssertEqual(AIPolishLogic.visibleCharacterCount(before: "😀😀", after: "字"), 3)
  }

  func testEnabledRequiresFullAccessValidURLAndIdlePhase() {
    let url = URL(string: "https://example.workers.dev")!
    let text = String(repeating: "字", count: 11)

    XCTAssertTrue(AIPolishLogic.isEnabled(hasFullAccess: true, url: url, before: text, after: nil))
    XCTAssertFalse(AIPolishLogic.isEnabled(hasFullAccess: false, url: url, before: text, after: nil), "完全访问未开不可用")
    XCTAssertFalse(AIPolishLogic.isEnabled(hasFullAccess: true, url: nil, before: text, after: nil), "地址未填/非法不可用")
    XCTAssertFalse(AIPolishLogic.isEnabled(hasFullAccess: true, url: url, before: "短", after: nil), "可见字符数不足不可用")
    XCTAssertFalse(AIPolishLogic.isEnabled(hasFullAccess: true, url: url, before: text, after: nil, phase: .requesting(original: text, target: .full)), "请求中不可用")
    XCTAssertFalse(AIPolishLogic.isEnabled(hasFullAccess: true, url: url, before: text, after: nil, phase: .result(original: text, polished: "润色", target: .full)), "结果态不可用")
  }

  // MARK: - 协议

  func testRequestEncodesTextAndOptionalTokenHeader() throws {
    let url = URL(string: "https://example.workers.dev/polish")!
    let request = try AIPolishProtocol.makeRequest(url: url, text: "你好世界")
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.url, url)
    XCTAssertEqual(request.timeoutInterval, 10, accuracy: 0.0001)
    XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    XCTAssertNil(request.value(forHTTPHeaderField: AIPolishConfig.tokenHeaderName))
    let body = try XCTUnwrap(request.httpBody)
    let decoded = try JSONDecoder().decode(AIPolishRequestPayload.self, from: body)
    XCTAssertEqual(decoded.text, "你好世界")
    // 请求体键名严格是 text
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(json["text"] as? String, "你好世界")
    XCTAssertEqual(json.count, 1)

    let withToken = try AIPolishProtocol.makeRequest(url: url, text: "你好世界", token: "secret-token")
    XCTAssertEqual(withToken.value(forHTTPHeaderField: AIPolishConfig.tokenHeaderName), "secret-token")

    // 非 https 地址拒绝构造
    XCTAssertThrowsError(try AIPolishProtocol.makeRequest(url: URL(string: "http://example.workers.dev")!, text: "x")) {
      XCTAssertEqual($0 as? AIPolishError, .invalidAddress)
    }
  }

  func testResponseParsingTrimsAndRejectsInvalid() throws {
    let ok = Data("{\"result\":\"  润色后的文本 \\n\"}".utf8)
    XCTAssertEqual(try AIPolishProtocol.parseResponse(data: ok, statusCode: 200), "润色后的文本")

    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{}".utf8), statusCode: 200)) {
      XCTAssertEqual($0 as? AIPolishError, .invalidResponse)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{\"result\":\"   \"}".utf8), statusCode: 200)) {
      XCTAssertEqual($0 as? AIPolishError, .emptyResult)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("not-json".utf8), statusCode: 200)) {
      XCTAssertEqual($0 as? AIPolishError, .invalidResponse)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{\"result\":\"x\"}".utf8), statusCode: 500)) {
      XCTAssertEqual($0 as? AIPolishError, .serviceBusy)
      XCTAssertTrue(($0 as? AIPolishError)?.errorDescription?.contains("服务繁忙") == true)
    }

    // 3.2.46: 服务端错误映射成人话，不再只显示「服务返回 HTTP xxx」
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{\"error\":\"auth_failed\"}".utf8), statusCode: 401)) {
      XCTAssertEqual($0 as? AIPolishError, .unauthorized)
      XCTAssertTrue(($0 as? AIPolishError)?.errorDescription?.contains("鉴权失败") == true)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{\"error\":\"rate_limited\"}".utf8), statusCode: 429)) {
      XCTAssertEqual($0 as? AIPolishError, .quotaExceeded)
      XCTAssertTrue(($0 as? AIPolishError)?.errorDescription?.contains("额度") == true)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{\"error\":\"empty_text\"}".utf8), statusCode: 400)) {
      XCTAssertEqual($0 as? AIPolishError, .badRequest("要润色的文字为空"))
      XCTAssertTrue(($0 as? AIPolishError)?.errorDescription?.contains("要润色的文字为空") == true)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{\"error\":\"empty_result\"}".utf8), statusCode: 502)) {
      XCTAssertEqual($0 as? AIPolishError, .emptyResult)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{\"error\":\"model_error\"}".utf8), statusCode: 502)) {
      XCTAssertEqual($0 as? AIPolishError, .serviceBusy)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{}".utf8), statusCode: 503)) {
      XCTAssertEqual($0 as? AIPolishError, .serviceBusy)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{}".utf8), statusCode: 504)) {
      XCTAssertEqual($0 as? AIPolishError, .timeout)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{}".utf8), statusCode: 404)) {
      XCTAssertEqual($0 as? AIPolishError, .server(404))
      XCTAssertTrue(($0 as? AIPolishError)?.errorDescription?.contains("地址不存在") == true)
    }
    XCTAssertThrowsError(try AIPolishProtocol.parseResponse(data: Data("{}".utf8), statusCode: 418)) {
      XCTAssertEqual($0 as? AIPolishError, .server(418))
      let desc = ($0 as? AIPolishError)?.errorDescription ?? ""
      XCTAssertTrue(desc.contains("异常状态") && desc.contains("418"), "未知状态码也要有可读说明，实际：\(desc)")
    }
  }

  func testErrorMapping() {
    XCTAssertEqual(AIPolishProtocol.mapError(URLError(.timedOut)), .timeout)
    XCTAssertEqual(AIPolishProtocol.mapError(URLError(.cancelled)), .cancelled)
    XCTAssertEqual(AIPolishProtocol.mapError(AIPolishError.emptyResult), .emptyResult)
    if case .network(let message) = AIPolishProtocol.mapError(URLError(.notConnectedToInternet)) {
      XCTAssertTrue(message.contains("没有网络"), "网络不通要给人话说明，实际：\(message)")
    } else {
      XCTFail("URLError.notConnectedToInternet should map to .network")
    }
    if case .network(let message) = AIPolishProtocol.mapError(URLError(.cannotFindHost)) {
      XCTAssertTrue(message.contains("找不到服务器"), "实际：\(message)")
    } else {
      XCTFail("URLError.cannotFindHost should map to .network")
    }
    XCTAssertTrue(AIPolishError.notConfigured.errorDescription?.contains("未填写") == true)
    XCTAssertTrue(AIPolishError.invalidAddress.errorDescription?.contains("不合法") == true)
    XCTAssertTrue(AIPolishError.timeout.errorDescription?.contains("超时") == true)
    XCTAssertTrue(AIPolishError.quotaExceeded.errorDescription?.contains("额度") == true)
    XCTAssertTrue(AIPolishError.serviceBusy.errorDescription?.contains("服务繁忙") == true)
    XCTAssertTrue(AIPolishError.unauthorized.errorDescription?.contains("鉴权") == true)
    // 未知错误也要有可读说明
    let unknown = AIPolishProtocol.mapError(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"]))
    let desc = unknown.errorDescription ?? ""
    XCTAssertFalse(desc.isEmpty)
    XCTAssertTrue(desc.contains("网络") || desc.contains("失败"), "未知错误说明：\(desc)")
  }

  // MARK: - 状态机

  func testStateMachineTransitions() {
    var machine = AIPolishStateMachine()
    XCTAssertEqual(machine.phase, .idle)
    XCTAssertFalse(machine.receiveResult(polished: "x"), "idle 不能直接收结果")
    XCTAssertFalse(machine.beginRequest(original: ""), "空原文不发请求")

    XCTAssertTrue(machine.beginRequest(original: "原文"))
    XCTAssertEqual(machine.phase, .requesting(original: "原文", target: .full))
    XCTAssertFalse(machine.beginRequest(original: "另一段"), "请求中不能重复发")
    let retriedWhileRequesting = machine.retry()
    XCTAssertNil(retriedWhileRequesting, "请求中不能重新润色")

    XCTAssertTrue(machine.receiveResult(polished: " 结果 "))
    XCTAssertEqual(machine.phase, .result(original: "原文", polished: "结果", target: .full))
    XCTAssertTrue(machine.isShowingResult)

    // 重新润色：对原文重发，不是对结果
    XCTAssertEqual(machine.retry(), "原文")
    XCTAssertEqual(machine.phase, .requesting(original: "原文", target: .full))

    // 3.2.46: 失败态保留具体原因，等用户点取消才回 idle
    XCTAssertTrue(machine.fail(reason: "服务繁忙，请稍后再试"))
    XCTAssertEqual(machine.phase, .failed(reason: "服务繁忙，请稍后再试"))
    XCTAssertTrue(machine.isShowingFailure)
    XCTAssertEqual(machine.failureReason, "服务繁忙，请稍后再试")
    XCTAssertTrue(machine.cancel())
    XCTAssertEqual(machine.phase, .idle)
    XCTAssertFalse(machine.isShowingFailure)

    XCTAssertTrue(machine.presentFailure(reason: "选区超过 2000 字"))
    XCTAssertEqual(machine.phase, .failed(reason: "选区超过 2000 字"))
    XCTAssertTrue(machine.cancel())
    XCTAssertEqual(machine.phase, .idle)

    XCTAssertTrue(machine.beginRequest(original: "原文"))
    XCTAssertTrue(machine.receiveResult(polished: "结果"))
    XCTAssertTrue(machine.cancel())
    XCTAssertEqual(machine.phase, .idle)
    XCTAssertFalse(machine.cancel(), "idle 再取消是 no-op")
  }

  func testReplacementRequiresUnchangedOriginal() {
    var machine = AIPolishStateMachine()
    XCTAssertTrue(machine.beginRequest(original: "要润色的原文"))
    XCTAssertTrue(machine.receiveResult(polished: "润色结果"))
    XCTAssertEqual(
      machine.replacement(currentBeforeInput: "要润色的原文"),
      AIPolishReplacement(original: "要润色的原文", polished: "润色结果"))
    XCTAssertNil(machine.replacement(currentBeforeInput: "要润色的原文改"), "原文变化必须放弃替换")
    XCTAssertNil(machine.replacement(currentBeforeInput: nil))
    XCTAssertTrue(machine.finishReplacement())
    XCTAssertEqual(machine.phase, .idle)
    XCTAssertNil(machine.replacement(currentBeforeInput: "要润色的原文"), "替换完成后不再有结果")
  }

  // MARK: - Store 异步流程

  func testStoreRequestSuccessRetryAndReplace() throws {
    let defaults = makeDefaults()
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    let url = try XCTUnwrap(AIPolishConfig.workersURL(from: defaults))
    let stub = StubAIPolishTransport()
    stub.results = [
      .success((Data("{\"result\":\"润色后的文本\"}".utf8), httpResponse(status: 200))),
      .success((Data("{\"result\":\"再次润色\"}".utf8), httpResponse(status: 200))),
    ]
    let store = AIPolishStore(transport: stub, defaults: defaults)
    let original = "这是一段需要润色的文字"
    store.refreshAvailability(hasFullAccess: true, before: original, after: nil)
    XCTAssertTrue(store.isEnabled)

    var exp = expectation(description: "first result")
    var token: AnyCancellable? = store.$phase.dropFirst().sink { phase in
      if case .result = phase { exp.fulfill() }
    }
    XCTAssertTrue(store.request(original: original, url: url))
    XCTAssertEqual(store.phase, .requesting(original: original, target: .full))
    XCTAssertFalse(store.isEnabled, "请求中 AI 键变灰")
    XCTAssertEqual(store.notice, "正在润色…")
    wait(for: [exp], timeout: 2)
    token?.cancel()

    XCTAssertEqual(store.phase, .result(original: original, polished: "润色后的文本", target: .full))
    XCTAssertFalse(store.isEnabled, "结果态按键区被结果面板占据")
    XCTAssertNil(store.notice)
    XCTAssertEqual(stub.requests.count, 1)
    XCTAssertEqual(store.replacement(currentBeforeInput: original)?.polished, "润色后的文本")
    XCTAssertNil(store.replacement(currentBeforeInput: original + "改"))

    // 重新润色：重发原文
    exp = expectation(description: "retry result")
    token = store.$phase.dropFirst().sink { phase in
      if case .result(_, let polished, _) = phase, polished == "再次润色" { exp.fulfill() }
    }
    XCTAssertTrue(store.retry())
    wait(for: [exp], timeout: 2)
    token?.cancel()
    XCTAssertEqual(stub.requests.count, 2)
    let secondBody = try XCTUnwrap(stub.requests.last?.httpBody)
    XCTAssertEqual(try JSONDecoder().decode(AIPolishRequestPayload.self, from: secondBody).text, original)
    XCTAssertEqual(store.phase, .result(original: original, polished: "再次润色", target: .full))

    store.finishReplacement()
    XCTAssertEqual(store.phase, .idle)
    XCTAssertTrue(store.isEnabled, "替换完成后条件仍满足则恢复可用")
  }

  func testStoreTimeoutFailureRestoresEnabledAndShowsNotice() {
    let defaults = makeDefaults()
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    let url = AIPolishConfig.workersURL(from: defaults)!
    let stub = StubAIPolishTransport()
    stub.results = [.failure(URLError(.timedOut))]
    let store = AIPolishStore(transport: stub, defaults: defaults)
    let original = "这是一段需要润色的文字"
    store.refreshAvailability(hasFullAccess: true, before: original, after: nil)
    XCTAssertTrue(store.isEnabled)

    let exp = expectation(description: "failure enters failed phase")
    var token: AnyCancellable? = store.$phase.dropFirst().sink { phase in
      if case .failed = phase { exp.fulfill() }
    }
    XCTAssertTrue(store.request(original: original, url: url))
    wait(for: [exp], timeout: 2)
    token?.cancel()

    XCTAssertTrue(store.phase == .failed(reason: "请求超时，请检查网络后重试"))
    XCTAssertTrue(store.isShowingPanel, "失败态保留面板显示具体原因")
    XCTAssertFalse(store.isEnabled, "失败面板占据时 AI 键不可用")
    XCTAssertEqual(store.failureReason, "请求超时，请检查网络后重试")
    XCTAssertNil(store.notice, "失败原因在面板里，不再叠 toast")

    store.cancel()
    XCTAssertEqual(store.phase, .idle)
    XCTAssertFalse(store.isShowingPanel)
    XCTAssertTrue(store.isEnabled, "取消失败面板后恢复可用")
  }

  func testStoreCancelResetsAndIgnoresLateResponse() {
    let defaults = makeDefaults()
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    let url = AIPolishConfig.workersURL(from: defaults)!
    let stub = StubAIPolishTransport()
    stub.results = [.success((Data("{\"result\":\"迟到的结果\"}".utf8), httpResponse(status: 200)))]
    let store = AIPolishStore(transport: stub, defaults: defaults)
    let original = "这是一段需要润色的文字"
    store.refreshAvailability(hasFullAccess: true, before: original, after: nil)
    XCTAssertTrue(store.request(original: original, url: url))
    store.cancel()
    XCTAssertEqual(store.phase, .idle)
    XCTAssertTrue(store.isEnabled)
    XCTAssertNil(store.notice)

    let done = expectation(description: "late response ignored")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done.fulfill() }
    wait(for: [done], timeout: 1)
    XCTAssertEqual(store.phase, .idle, "取消后迟到的响应不得改回结果态")
  }

  func testAbandonReplacementResetsAndShowsNotice() throws {
    let defaults = makeDefaults()
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    let stub = StubAIPolishTransport()
    stub.results = [.success((Data("{\"result\":\"润色后的文本\"}".utf8), httpResponse(status: 200)))]
    let store = AIPolishStore(transport: stub, defaults: defaults)
    let original = "这是一段需要润色的文字"
    store.refreshAvailability(hasFullAccess: true, before: original, after: nil)
    let exp = expectation(description: "result before abandon")
    var token: AnyCancellable? = store.$phase.dropFirst().sink { phase in
      if case .result = phase { exp.fulfill() }
    }
    let url = try XCTUnwrap(AIPolishConfig.workersURL(from: defaults))
    XCTAssertTrue(store.request(original: original, url: url))
    wait(for: [exp], timeout: 2)
    token?.cancel()

    store.abandonReplacement(notice: "原文已变化，已放弃替换")
    XCTAssertEqual(store.phase, .idle)
    XCTAssertEqual(store.notice, "原文已变化，已放弃替换")
    XCTAssertTrue(store.isEnabled)
  }

  // MARK: - 3.2.44 扩展取文范围

  func testBackwardCaptureJoinsMultipleSentencesAndRestoresCursor() {
    // 模拟宿主只返回最后一句：每向左移动当前可见块长度，就读到前一句。
    var state = AIPolishBackwardCaptureState(initialBefore: "第三句。")
    XCTAssertEqual(state.captured, "第三句。")
    XCTAssertEqual(state.nextBackwardOffset, 4)

    let firstOffset = state.nextBackwardOffset!
    state.recordAppliedMove(offset: firstOffset)
    XCTAssertTrue(state.acceptEarlierContext("第二句。"))
    XCTAssertEqual(state.captured, "第二句。第三句。")
    XCTAssertEqual(state.nextBackwardOffset, 4)

    let secondOffset = state.nextBackwardOffset!
    state.recordAppliedMove(offset: secondOffset)
    XCTAssertTrue(state.acceptEarlierContext("第一句。"))
    XCTAssertEqual(state.captured, "第一句。第二句。第三句。")
    XCTAssertEqual(state.nextBackwardOffset, 4)
    XCTAssertEqual(state.restoreOffset, 8)

    // 已到文档开头：earlier 为空，不再接受，回移量保持累计值。
    XCTAssertFalse(state.acceptEarlierContext(""))
    XCTAssertEqual(state.captured, "第一句。第二句。第三句。")
    XCTAssertEqual(state.restoreOffset, 8)
  }

  func testBackwardCaptureHandlesFullContextWithoutMoving() {
    // 宿主本来就把整段前文都给全了：初始长度已达上限或整段作为一块，不额外重复。
    var state = AIPolishBackwardCaptureState(initialBefore: "第一句。第二句。", maxLength: 20)
    XCTAssertEqual(state.captured, "第一句。第二句。")
    let offset = state.nextBackwardOffset!
    XCTAssertEqual(offset, 8)
    state.recordAppliedMove(offset: offset)
    XCTAssertFalse(state.acceptEarlierContext(""), "移到文档开头读不到前文即停止")
    XCTAssertEqual(state.captured, "第一句。第二句。")
    XCTAssertEqual(state.restoreOffset, 8)
  }

  func testBackwardCaptureCapsAtMaximumSuffixAndKeepsRestoreDistance() {
    // 超过上限时只保留离光标最近的末尾部分，替换范围与 captured 一致。
    var state = AIPolishBackwardCaptureState(initialBefore: "第三句。", maxLength: 6)
    XCTAssertEqual(state.captured, "第三句。")
    state.recordAppliedMove(offset: 4)
    XCTAssertTrue(state.acceptEarlierContext("第二句。"))
    XCTAssertEqual(state.captured, "句。第三句。", "取末尾 6 个 Character")
    XCTAssertNil(state.nextBackwardOffset, "达到上限后不再移动光标")
    XCTAssertEqual(state.restoreOffset, 4, "回移量按实际移动记录，不按截断后的长度")
  }

  func testBackwardCaptureInitialOverLimitDoesNotMove() {
    let state = AIPolishBackwardCaptureState(initialBefore: "一二三四五六七八九十", maxLength: 5)
    XCTAssertEqual(state.captured, "六七八九十")
    XCTAssertNil(state.nextBackwardOffset)
    XCTAssertEqual(state.restoreOffset, 0)
    XCTAssertEqual(AIPolishLogic.suffixLimited("abcdef", maxLength: 0), "")
    XCTAssertEqual(AIPolishLogic.suffixLimited("abcdef", maxLength: 10), "abcdef")
  }

  func testReplacementUsesFullCapturedRangeNotOnlyLastSentence() {
    // 替换校验必须拿扩展取文后的完整原文；只看最后一句不能通过。
    var machine = AIPolishStateMachine()
    let original = "第一句需要润色。第二句也需要润色。"
    XCTAssertTrue(machine.beginRequest(original: original))
    XCTAssertTrue(machine.receiveResult(polished: "润色结果。"))
    XCTAssertNil(machine.replacement(currentBeforeInput: "第二句也需要润色。"), "只看最后一句不得通过校验")
    XCTAssertEqual(
      machine.replacement(currentBeforeInput: original),
      AIPolishReplacement(original: original, polished: "润色结果。"))
    XCTAssertEqual(machine.replacement(currentBeforeInput: original)?.original.count, original.count)
  }


  // MARK: - 3.2.46 向左分段取文驱动器（异步等待 / 句界恢复 / 回移兜底）

  private func makeCaptureDriver(
    host: FakeAIPolishHost,
    clock: FakeAIPolishClock,
    options: AIPolishBackwardCaptureDriver.Options = .init()
  ) -> AIPolishBackwardCaptureDriver {
    let environment = AIPolishBackwardCaptureDriver.Environment(
      readBefore: { host.before },
      readAfter: { host.after },
      adjust: { host.adjust($0) },
      observeSelectionChange: { host.observe($0) },
      scheduleAfter: { clock.schedule(after: $0, block: $1) },
      now: { clock.now }
    )
    return AIPolishBackwardCaptureDriver(environment: environment, options: options)
  }

  private func driveToCompletion(
    driver: AIPolishBackwardCaptureDriver,
    clock: FakeAIPolishClock,
    maxTime: TimeInterval = 10
  ) -> AIPolishBackwardCaptureDriver.Result? {
    var result: AIPolishBackwardCaptureDriver.Result?
    driver.start { result = $0 }
    var elapsed: TimeInterval = 0
    while result == nil, elapsed < maxTime {
      clock.advance(by: 0.01)
      elapsed += 0.01
    }
    return result
  }

  /// 模拟宿主只给光标前最后一句（含句号）。
  private func sentenceInclusiveBefore(_ document: String, _ cursor: Int) -> String {
    let prefix = Array(document.prefix(cursor))
    guard !prefix.isEmpty else { return "" }
    if prefix.last == "。" {
      var index = prefix.count - 2
      while index >= 0 {
        if prefix[index] == "。" { return String(prefix[(index + 1)...]) }
        index -= 1
      }
      return String(prefix)
    }
    var index = prefix.count - 1
    while index >= 0 {
      if prefix[index] == "。" { return String(prefix[(index + 1)...]) }
      index -= 1
    }
    return String(prefix)
  }

  /// 模拟宿主在句界（上一句刚结束且后面还有内容）把前文截断成空串；文档末尾仍给最后一句。
  private func sentenceBoundaryEmptyBefore(_ document: String, _ cursor: Int) -> String {
    let chars = Array(document)
    let prefix = Array(chars.prefix(cursor))
    guard !prefix.isEmpty else { return "" }
    if prefix.last == "。", cursor < chars.count { return "" }
    return sentenceInclusiveBefore(document, cursor)
  }

  /// 模拟宿主只给光标后到下一个句号（含）的文本。
  private func sentenceAfter(_ document: String, _ cursor: Int) -> String {
    let chars = Array(document)
    guard cursor < chars.count else { return "" }
    var result = ""
    var index = cursor
    while index < chars.count {
      result.append(chars[index])
      if chars[index] == "。" { break }
      index += 1
    }
    return result
  }

  func testBackwardCaptureDriverWaitsForAsyncHostUpdateAndCapturesAllSentences() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: sentenceAfter)
    host.clock = clock
    host.applyDelay = 0.05
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.3,
      restoreTimeout: 0.3,
      totalTimeout: 5.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text, "异步刷新后应拼接出整段多句，不再只剩最后一句")
    XCTAssertEqual(result?.restoreOffset, text.count)
    XCTAssertEqual(result?.cursorRestored, true)
    XCTAssertEqual(host.cursor, text.count, "光标必须回到原位")
    XCTAssertEqual(host.before, "第三句。")
    XCTAssertEqual(host.after, "")
    let positiveOffsets = host.adjustOffsets.filter { $0 > 0 }
    XCTAssertGreaterThan(positiveOffsets.count, 1, "3.2.48: 回移必须分步进行")
    XCTAssertEqual(positiveOffsets.reduce(0, +), text.count, "分步回移总量必须等于实际左移量")
    XCTAssertEqual(host.observerCount, 0, "结束后必须退订选区回调")
  }

  func testBackwardCaptureDriverRecoversSentenceBoundaryEmptyBefore() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceBoundaryEmptyBefore,
      afterProvider: sentenceAfter)
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 0.1,
      totalTimeout: 5.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text, "句界返回空串时应向左探 1 格并从 after 补回句号")
    XCTAssertEqual(result?.cursorRestored, true)
    XCTAssertEqual(host.cursor, text.count)
    XCTAssertEqual(host.before, "第三句。")
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureDriverStopsWhenHostIgnoresMoveAndDoesNotRestore() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: sentenceAfter)
    host.ignoreMoves = true
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 0.1,
      totalTimeout: 2.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, "第三句。", "宿主不响应移动时只保留初始前文")
    XCTAssertEqual(result?.restoreOffset, 0, "未生效的移动不得计入回移量")
    XCTAssertEqual(result?.cursorRestored, true)
    XCTAssertEqual(result?.captureIncomplete, true, "宿主不响应时必须标记取文不完整，不能静默只润最后一句")
    XCTAssertEqual(host.adjustOffsets, [-4], "不响应时不得再发回移指令")
    XCTAssertEqual(host.cursor, text.count)
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureDriverHonorsMaxLengthAndRestoresCursor() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: sentenceAfter)
    let options = AIPolishBackwardCaptureDriver.Options(
      maxLength: 6,
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 0.1,
      totalTimeout: 2.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, "句。第三句。")
    XCTAssertEqual(result?.restoreOffset, 4, "回移量按实际移动记录，不按截断后的长度")
    XCTAssertEqual(result?.cursorRestored, true)
    XCTAssertEqual(host.cursor, text.count)
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureDriverReportsRestoreFailure() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: sentenceAfter)
    host.ignorePositiveMoves = true
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 0.1,
      totalTimeout: 2.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text)
    XCTAssertEqual(result?.cursorRestored, false, "回移超时未回到原位时必须明确报告失败")
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureStateBridgingGap() {
    var state = AIPolishBackwardCaptureState(initialBefore: "第三句。")
    state.recordAppliedMove(offset: 4)
    XCTAssertTrue(state.acceptEarlierContext("第二句", bridgingGap: "。"))
    XCTAssertEqual(state.captured, "第二句。第三句。")
    XCTAssertEqual(state.chunk, "第二句")
    XCTAssertEqual(state.nextBackwardOffset, 3)
    XCTAssertFalse(state.acceptEarlierContext("", bridgingGap: "。"))
    XCTAssertEqual(state.captured, "第二句。第三句。")
  }

  func testStorePanelStateCoversRequestingAndResult() throws {
    let defaults = makeDefaults()
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    let url = try XCTUnwrap(AIPolishConfig.workersURL(from: defaults))
    let stub = StubAIPolishTransport()
    stub.results = [.success((Data("{\"result\":\"润色结果\"}".utf8), httpResponse(status: 200)))]
    let store = AIPolishStore(transport: stub, defaults: defaults)
    let original = "这是一段需要润色的文字"
    store.refreshAvailability(hasFullAccess: true, before: original, after: nil)
    XCTAssertFalse(store.isShowingPanel)

    store.beginPreparing()
    XCTAssertTrue(store.isShowingPanel, "点 AI 后取文准备阶段也要盖住按键区")
    store.endPreparing()
    XCTAssertFalse(store.isShowingPanel)

    let exp = expectation(description: "result")
    var token: AnyCancellable? = store.$phase.dropFirst().sink { phase in
      if case .result = phase { exp.fulfill() }
    }
    XCTAssertTrue(store.request(original: original, url: url))
    XCTAssertTrue(store.isRequesting)
    XCTAssertTrue(store.isShowingPanel, "请求中态也要盖住按键区，显示居中的润色中标签")
    wait(for: [exp], timeout: 2)
    token?.cancel()
    XCTAssertFalse(store.isRequesting)
    XCTAssertTrue(store.isShowingPanel)
    store.cancel()
    XCTAssertFalse(store.isShowingPanel)
  }

  // MARK: - 3.2.46 追加：异步 before 晚到 / 取消回移 / 失败态与取消

  func testBackwardCaptureDriverWaitsForBeforeEvenIfAfterUpdatesFirst() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: sentenceAfter)
    host.clock = clock
    host.applyDelay = 0.02
    host.beforeLag = 0.05
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.01,
      stepTimeout: 0.3,
      restoreTimeout: 0.3,
      totalTimeout: 5.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text, "after 先变、before 后变时也必须等到 before 刷新再读下一段")
    XCTAssertEqual(result?.captureIncomplete, false)
    XCTAssertEqual(result?.cursorRestored, true)
    XCTAssertEqual(host.cursor, text.count)
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureDriverCancelRestoresCursor() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: sentenceAfter)
    host.clock = clock
    host.applyDelay = 0.05
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.3,
      restoreTimeout: 0.3,
      totalTimeout: 5.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    var result: AIPolishBackwardCaptureDriver.Result?
    driver.start { result = $0 }
    clock.advance(by: 0.06)
    XCTAssertEqual(host.cursor, 8, "第一段已向左移动")
    driver.cancel()
    clock.advance(by: 0.2)
    XCTAssertNil(result, "取消后不再回调 completion")
    XCTAssertEqual(host.cursor, text.count, "取消时必须把光标移回原位")
    XCTAssertEqual(host.observerCount, 0, "取消后必须退订选区回调")
  }

  // MARK: - 3.2.47 真机宿主恢复校验（before 只给最后一句 / after 截断）

  func testBackwardCaptureDriverRestoresWhenRealHostTruncatesAfterInput() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。第四句。"
    let cursor = 8 // 光标在「第二句。」之后，后面还有两句
    var hostRef: FakeAIPolishHost!
    let host = FakeAIPolishHost(
      text: text,
      cursor: cursor,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: { document, cursor in
        let chars = Array(document)
        let full = String(chars[min(cursor, chars.count)...])
        // 模拟真机：初始读时 after 给较长的后文；光标移动过后只截断到下一句（含句号）。
        if hostRef?.adjustOffsets.isEmpty ?? true { return full }
        return self.sentenceAfter(document, cursor)
      })
    hostRef = host
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 0.2,
      totalTimeout: 3.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, "第一句。第二句。")
    XCTAssertEqual(result?.captureIncomplete, false)
    XCTAssertEqual(result?.cursorRestored, true, "after 被截断到下一句不得把已回移的光标判成恢复失败")
    XCTAssertEqual(host.cursor, cursor, "光标必须回到原位")
    XCTAssertEqual(host.document, text, "取文/回移不得改动原文")
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureDriverRestoresWhenRealHostTruncatesBeforeToLastSentence() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    var hostRef: FakeAIPolishHost!
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: { document, cursor in
        // 模拟真机：初始可见块给最后两句，光标一动过后 before 只给最后一句。
        if (hostRef?.adjustOffsets.isEmpty ?? true), cursor == text.count {
          return "第二句。第三句。"
        }
        return self.sentenceInclusiveBefore(document, cursor)
      },
      afterProvider: sentenceAfter)
    hostRef = host
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 0.2,
      totalTimeout: 3.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text, "句界截断前仍要拼出整段多句")
    XCTAssertEqual(result?.captureIncomplete, false)
    XCTAssertEqual(result?.cursorRestored, true, "before 只给最后一句时按可见块后缀宽容判定为已恢复")
    XCTAssertEqual(host.cursor, text.count)
    XCTAssertEqual(host.document, text)
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureDriverDoesNotFalselyAcceptTruncatedAfterWhenCursorNotRestored() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。第四句。"
    let cursor = 8
    var hostRef: FakeAIPolishHost!
    let host = FakeAIPolishHost(
      text: text,
      cursor: cursor,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: { document, cursor in
        let chars = Array(document)
        let full = String(chars[min(cursor, chars.count)...])
        if hostRef?.adjustOffsets.isEmpty ?? true { return full }
        return self.sentenceAfter(document, cursor)
      })
    hostRef = host
    host.ignorePositiveMoves = true
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 0.1,
      totalTimeout: 2.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.cursorRestored, false, "回移没生效时必须明确报失败，宽容判定不得误放行")
    XCTAssertEqual(host.document, text, "恢复失败时原文必须保持不变")
    XCTAssertEqual(host.observerCount, 0)
  }

  // MARK: - 3.2.48 宿主单次正向移动截断 / 句界停：分步回移必须真回位

  func testBackwardCaptureDriverRestoresCursorWhenHostCapsSinglePositiveMove() {
    let clock = FakeAIPolishClock()
    let text = "第一句。第二句。第三句。"
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: sentenceInclusiveBefore,
      afterProvider: sentenceAfter)
    host.clock = clock
    host.maxPositiveMove = 2
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 2.0,
      totalTimeout: 3.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text, "分步回移前应已取到完整多句前文")
    XCTAssertEqual(result?.restoreOffset, text.count)
    XCTAssertEqual(result?.cursorRestored, true, "宿主单次正向移动被截断时也必须分步回到原位")
    XCTAssertEqual(host.cursor, text.count, "光标必须真回到原位")
    XCTAssertEqual(host.before, "第三句。")
    XCTAssertEqual(host.after, "")
    let positiveOffsets = host.adjustOffsets.filter { $0 > 0 }
    XCTAssertGreaterThan(positiveOffsets.count, 1, "单次正向移动被截断后必须继续分步回移")
    XCTAssertEqual(host.document, text, "回移不得改动原文")
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureDriverRestoresCursorWhenHostStopsPositiveMoveAtSentenceBoundary() {
    let clock = FakeAIPolishClock()
    let text = "一。二。三。"
    var hostRef: FakeAIPolishHost!
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: { document, cursor in
        // 初始宿主把前两句作为一块给出，回移时大步会跨过句界。
        if (hostRef?.adjustOffsets.isEmpty ?? true), cursor == text.count {
          return "二。三。"
        }
        return self.sentenceInclusiveBefore(document, cursor)
      },
      afterProvider: sentenceAfter)
    hostRef = host
    host.clock = clock
    host.stopPositiveAtSentenceBoundary = true
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 2.0,
      totalTimeout: 3.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text, "句界停住回移前应已取到完整多句前文")
    XCTAssertEqual(result?.restoreOffset, text.count)
    XCTAssertEqual(result?.cursorRestored, true, "宿主在句界停住大步回移时也必须继续分步回到原位")
    XCTAssertEqual(host.cursor, text.count, "光标必须真回到原位")
    XCTAssertEqual(host.document, text, "回移不得改动原文")
    let positiveOffsets = host.adjustOffsets.filter { $0 > 0 }
    XCTAssertGreaterThan(positiveOffsets.count, 1, "句界停住后必须继续分步回移")
    XCTAssertEqual(host.observerCount, 0)
  }

  // MARK: - 3.2.49 宿主左移只生效 1 格：拼接去重叠 + 实际位移

  func testBackwardCaptureDriverDeduplicatesWhenHostMovesLeftOnlyOneCharacter() {
    let clock = FakeAIPolishClock()
    let text = "一二三四五六七八九十一二三四五六七"
    XCTAssertEqual(text.count, 17)
    let host = FakeAIPolishHost(
      text: text,
      beforeProvider: { document, cursor in
        String(Array(document).prefix(cursor))
      },
      afterProvider: { document, cursor in
        String(Array(document).dropFirst(cursor))
      })
    host.clock = clock
    host.maxNegativeMove = 1
    let options = AIPolishBackwardCaptureDriver.Options(
      pollInterval: 0.02,
      stepTimeout: 0.1,
      restoreTimeout: 2.0,
      totalTimeout: 5.0)
    let driver = makeCaptureDriver(host: host, clock: clock, options: options)
    let result = driveToCompletion(driver: driver, clock: clock)

    XCTAssertEqual(result?.captured, text, "宿主每次只左移 1 格时不得把同一段反复拼入")
    XCTAssertEqual(result?.restoreOffset, 17, "回移量按实际确认生效的左移量累计")
    XCTAssertEqual(result?.cursorRestored, true)
    XCTAssertEqual(host.cursor, text.count, "光标必须回到原位")
    XCTAssertEqual(host.document, text)
    XCTAssertEqual(host.observerCount, 0)
  }

  func testBackwardCaptureStateGapBeforeChunk() {
    let state = AIPolishBackwardCaptureState(initialBefore: "第二句。")
    XCTAssertEqual(state.gapBeforeChunk(in: "。第二句。"), "。")
    XCTAssertEqual(state.gapBeforeChunk(in: "第二句。"), "")
    XCTAssertEqual(state.gapBeforeChunk(in: "无关文本"), "")
  }

  func testStoreServerFailureShowsHumanReasonAndCancel() throws {
    let defaults = makeDefaults()
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    let url = try XCTUnwrap(AIPolishConfig.workersURL(from: defaults))
    let stub = StubAIPolishTransport()
    stub.results = [.success((
      Data("{\"error\":\"rate_limited\"}".utf8),
      httpResponse(status: 429)))]
    let store = AIPolishStore(transport: stub, defaults: defaults)
    let original = "这是一段需要润色的文字"
    store.refreshAvailability(hasFullAccess: true, before: original, after: nil)
    XCTAssertTrue(store.isEnabled)

    let exp = expectation(description: "failed phase")
    var token: AnyCancellable? = store.$phase.dropFirst().sink { phase in
      if case .failed = phase { exp.fulfill() }
    }
    XCTAssertTrue(store.request(original: original, url: url))
    wait(for: [exp], timeout: 2)
    token?.cancel()

    let reason = store.failureReason ?? ""
    XCTAssertTrue(reason.contains("额度") || reason.contains("频繁"), "应显示额度/频率人话，实际：\(reason)")
    XCTAssertFalse(reason.contains("HTTP 429") && !reason.contains("额度"), "不能只显示 HTTP 状态码")
    XCTAssertTrue(store.isShowingPanel)
    XCTAssertNil(store.notice)

    store.cancel()
    XCTAssertEqual(store.phase, .idle)
    XCTAssertFalse(store.isShowingPanel)
    XCTAssertNil(store.failureReason)
    XCTAssertTrue(store.isEnabled)
  }

  func testStorePreflightFailurePanelAndCancel() {
    let store = AIPolishStore(transport: StubAIPolishTransport(), defaults: makeDefaults())
    store.showFailure(reason: "选区超过 2000 字，无法润色，请缩短选区后重试")
    XCTAssertTrue(store.isShowingPanel, "本地预检失败也走同一失败面板")
    XCTAssertFalse(store.isEnabled)
    XCTAssertEqual(store.failureReason, "选区超过 2000 字，无法润色，请缩短选区后重试")
    XCTAssertNil(store.notice)

    store.cancel()
    XCTAssertFalse(store.isShowingPanel)
    XCTAssertEqual(store.phase, .idle)
    XCTAssertNil(store.failureReason)
  }

  // MARK: - 3.2.45 选区优先

  func testEligibilityUsesSelectionLengthWhenSelected() {
    let ten = String(repeating: "选", count: 10)
    let eleven = String(repeating: "选", count: 11)
    let longFullText = String(repeating: "全", count: 50)

    // 有选区：只看选区长度，与全文长度无关
    XCTAssertFalse(
      AIPolishLogic.isEligibleText(before: longFullText, after: longFullText, selectedText: ten),
      "选区正好 10 字不可用，即使全文很长")
    XCTAssertTrue(
      AIPolishLogic.isEligibleText(before: nil, after: nil, selectedText: eleven),
      "选区超过 10 字可用，即使没有前后文")
    XCTAssertFalse(
      AIPolishLogic.isEligibleText(before: longFullText, after: nil, selectedText: "短"),
      "选区短于阈值时不得回退到全文长度判定")

    // 无选区（nil / 空串）：沿用全文长度判定
    XCTAssertTrue(AIPolishLogic.isEligibleText(before: eleven, after: nil, selectedText: nil))
    XCTAssertTrue(AIPolishLogic.isEligibleText(before: eleven, after: nil, selectedText: ""))
    XCTAssertFalse(AIPolishLogic.isEligibleText(before: ten, after: nil, selectedText: ""))

    // isEnabled 同步按选区口径
    let url = URL(string: "https://example.workers.dev")!
    XCTAssertTrue(AIPolishLogic.isEnabled(hasFullAccess: true, url: url, before: nil, after: nil, selectedText: eleven))
    XCTAssertFalse(AIPolishLogic.isEnabled(hasFullAccess: true, url: url, before: longFullText, after: nil, selectedText: ten))
    XCTAssertFalse(
      AIPolishLogic.isEnabled(hasFullAccess: false, url: url, before: nil, after: nil, selectedText: eleven),
      "选区模式下仍要求完全访问")
  }

  func testSelectionTargetAndLengthLimit() {
    XCTAssertEqual(AIPolishLogic.target(forSelectedText: nil), .full)
    XCTAssertEqual(AIPolishLogic.target(forSelectedText: ""), .full)
    XCTAssertEqual(AIPolishLogic.target(forSelectedText: "选中的字"), .selection)

    let atLimit = String(repeating: "字", count: AIPolishLogic.maximumContextLength)
    let overLimit = atLimit + "多"
    XCTAssertTrue(AIPolishLogic.isSelectionWithinLimit(atLimit), "正好 2000 字允许")
    XCTAssertFalse(AIPolishLogic.isSelectionWithinLimit(overLimit), "超过 2000 字拒绝，不截断")
    XCTAssertEqual(AIPolishLogic.maximumContextLength, 2000)
    // 按 Character 计数：emoji 算 1 个
    let emojiSelection = String(repeating: "😀", count: 2000)
    XCTAssertTrue(AIPolishLogic.isSelectionWithinLimit(emojiSelection))
    XCTAssertFalse(AIPolishLogic.isSelectionWithinLimit(emojiSelection + "😀"))
  }

  func testStateMachineSelectionTargetReplacementValidation() {
    var machine = AIPolishStateMachine()
    let original = "选中的一段需要润色的文字"
    XCTAssertTrue(machine.beginRequest(original: original, target: .selection))
    XCTAssertEqual(machine.phase, .requesting(original: original, target: .selection))
    XCTAssertTrue(machine.receiveResult(polished: "润色后的选区"))
    XCTAssertEqual(machine.phase, .result(original: original, polished: "润色后的选区", target: .selection))
    XCTAssertEqual(machine.resultTarget, .selection)

    // 选区模式只认选区重读：全等才替换
    XCTAssertEqual(
      machine.replacement(currentSelection: original),
      AIPolishReplacement(original: original, polished: "润色后的选区"))
    XCTAssertNil(machine.replacement(currentSelection: original + "改"), "选区变化必须放弃")
    XCTAssertNil(machine.replacement(currentSelection: ""), "选区清空必须放弃")
    XCTAssertNil(machine.replacement(currentSelection: nil), "选区为 nil 必须放弃")
    XCTAssertNil(
      machine.replacement(currentBeforeInput: original),
      "选区模式不得用光标前文校验，也不得回退全文替换")

    // 重新润色：重发原文且保留选区模式
    XCTAssertEqual(machine.retry(), original)
    XCTAssertEqual(machine.phase, .requesting(original: original, target: .selection))
    XCTAssertTrue(machine.receiveResult(polished: "再次润色"))
    XCTAssertEqual(machine.resultTarget, .selection)
    XCTAssertTrue(machine.finishReplacement())
    XCTAssertEqual(machine.phase, .idle)
    XCTAssertNil(machine.resultTarget)
  }

  func testStateMachineFullTargetRejectsSelectionReplacement() {
    var machine = AIPolishStateMachine()
    let original = "全文模式下的原文"
    XCTAssertTrue(machine.beginRequest(original: original))
    XCTAssertEqual(machine.phase, .requesting(original: original, target: .full))
    XCTAssertTrue(machine.receiveResult(polished: "润色结果"))
    XCTAssertEqual(machine.resultTarget, .full)
    XCTAssertNil(machine.replacement(currentSelection: original), "全文模式不得走选区校验")
    XCTAssertNotNil(machine.replacement(currentBeforeInput: original))
  }

  func testStoreSelectionRequestRetryAndReplacement() throws {
    let defaults = makeDefaults()
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    let url = try XCTUnwrap(AIPolishConfig.workersURL(from: defaults))
    let stub = StubAIPolishTransport()
    stub.results = [
      .success((Data("{\"result\":\"选区润色\"}".utf8), httpResponse(status: 200))),
      .success((Data("{\"result\":\"选区再润色\"}".utf8), httpResponse(status: 200))),
    ]
    let store = AIPolishStore(transport: stub, defaults: defaults)
    let fullText = String(repeating: "全", count: 50)
    let selection = "选中的这一段文字需要润色"

    // 全文很长但选区只有 5 字：AI 键不可用（按选区长度判定）
    store.refreshAvailability(hasFullAccess: true, before: fullText, after: nil, selectedText: "五个字选区")
    XCTAssertFalse(store.isEnabled, "有选区时按选区长度判定启用")

    store.refreshAvailability(hasFullAccess: true, before: fullText, after: nil, selectedText: selection)
    XCTAssertTrue(store.isEnabled)

    var exp = expectation(description: "selection result")
    var token: AnyCancellable? = store.$phase.dropFirst().sink { phase in
      if case .result = phase { exp.fulfill() }
    }
    XCTAssertTrue(store.request(original: selection, url: url, token: nil, target: .selection))
    XCTAssertEqual(store.phase, .requesting(original: selection, target: .selection))
    XCTAssertEqual(store.resultTarget, nil)
    XCTAssertFalse(store.isEnabled, "请求中 AI 键变灰")
    wait(for: [exp], timeout: 2)
    token?.cancel()

    XCTAssertEqual(store.phase, .result(original: selection, polished: "选区润色", target: .selection))
    XCTAssertEqual(store.resultTarget, .selection)
    // 请求体只发选区原文，不混入全文
    let firstBody = try XCTUnwrap(stub.requests.first?.httpBody)
    XCTAssertEqual(try JSONDecoder().decode(AIPolishRequestPayload.self, from: firstBody).text, selection)

    // 替换校验只认选区
    XCTAssertNil(store.replacement(currentBeforeInput: selection), "选区模式不得用全文校验")
    XCTAssertNil(store.replacement(currentSelection: nil), "选区清空必须放弃")
    XCTAssertNil(store.replacement(currentSelection: selection + "改"), "选区变化必须放弃")
    XCTAssertEqual(store.replacement(currentSelection: selection)?.polished, "选区润色")

    // 重新润色：仍发选区原文、保留选区模式
    exp = expectation(description: "selection retry")
    token = store.$phase.dropFirst().sink { phase in
      if case .result(_, let polished, _) = phase, polished == "选区再润色" { exp.fulfill() }
    }
    XCTAssertTrue(store.retry())
    wait(for: [exp], timeout: 2)
    token?.cancel()
    XCTAssertEqual(stub.requests.count, 2)
    let secondBody = try XCTUnwrap(stub.requests.last?.httpBody)
    XCTAssertEqual(try JSONDecoder().decode(AIPolishRequestPayload.self, from: secondBody).text, selection)
    XCTAssertEqual(store.phase, .result(original: selection, polished: "选区再润色", target: .selection))

    store.finishReplacement()
    XCTAssertEqual(store.phase, .idle)
    XCTAssertTrue(store.isEnabled, "替换完成后选区仍在且条件满足则恢复可用")
  }

  // MARK: - 布局与样式

  func testLiquidGlassNineGridBottomRowHasAILeftOfSpace() {
    let store = AIPolishStore(transport: StubAIPolishTransport(), defaults: makeDefaults())
    let context = makeLiquidGlassContext(store: store)
    XCTAssertTrue(context.isLiquidGlassEnabled)
    let rows = ChineseNineGridLayoutProvider().actions(context: context)
    let bottom = rows.last ?? []
    XCTAssertEqual(bottom, [
      .keyboardType(.numericNineGrid),
      .keyboardType(.classifySymbolic),
      .aiPolish,
      .space,
      .keyboardType(.alphabetic(.lowercased)),
    ])
  }

  func testAIKeyTextAndDisabledVersusEnabledStyle() {
    let defaults = makeDefaults()
    let store = AIPolishStore(transport: StubAIPolishTransport(), defaults: defaults)
    let context = makeLiquidGlassContext(store: store)
    let appearance = StandardKeyboardAppearance(keyboardContext: context)
    XCTAssertEqual(appearance.buttonText(for: .aiPolish), "AI")
    XCTAssertEqual(appearance.buttonFontSize(for: .aiPolish), 16, accuracy: 0.0001)

    // 未填地址 / 未开完全访问：默认灰色
    let disabledBackground = appearance.buttonBackgroundColor(for: .aiPolish, isPressed: false)
    let disabledForeground = appearance.buttonForegroundColor(for: .aiPolish, isPressed: false)
    XCTAssertFalse(store.isEnabled)

    // 填地址 + 完全访问 + 可见字符 > 10：变为可用样式
    AIPolishConfig.setWorkersURLString("https://example.workers.dev", defaults: defaults)
    store.refreshAvailability(hasFullAccess: true, before: String(repeating: "字", count: 11), after: nil)
    XCTAssertTrue(store.isEnabled)
    let enabledBackground = appearance.buttonBackgroundColor(for: .aiPolish, isPressed: false)
    let enabledForeground = appearance.buttonForegroundColor(for: .aiPolish, isPressed: false)
    XCTAssertNotEqual(disabledBackground, enabledBackground)
    XCTAssertNotEqual(disabledForeground, enabledForeground)
  }
}
