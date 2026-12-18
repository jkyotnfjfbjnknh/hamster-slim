//
//  AIPolishConfigTest.swift
//
//  3.2.43: AI 润色配置存取与地址校验（App Group 共享 UserDefaults，注入测试实例）。
//  代码零内置地址；未填/非法时 workersURL 为 nil（键盘端 AI 键保持灰色）。
//

import Foundation
import XCTest

@testable import HamsterKit

final class AIPolishConfigTest: XCTestCase {
  private func makeDefaults() -> UserDefaults {
    let suite = "AIPolishConfigTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return defaults
  }

  func testValidatedWorkersURL() throws {
    XCTAssertEqual(
      try AIPolishConfig.validatedWorkersURL("  https://example.workers.dev/polish \n").absoluteString,
      "https://example.workers.dev/polish")

    XCTAssertThrowsError(try AIPolishConfig.validatedWorkersURL("http://example.workers.dev")) {
      XCTAssertEqual($0 as? AIPolishConfig.ValidationError, .httpsRequired)
    }
    XCTAssertThrowsError(try AIPolishConfig.validatedWorkersURL("not a url")) {
      XCTAssertEqual($0 as? AIPolishConfig.ValidationError, .invalidAddress)
    }
    XCTAssertThrowsError(try AIPolishConfig.validatedWorkersURL("")) {
      XCTAssertEqual($0 as? AIPolishConfig.ValidationError, .invalidAddress)
    }
    XCTAssertThrowsError(try AIPolishConfig.validatedWorkersURL("https://")) {
      XCTAssertEqual($0 as? AIPolishConfig.ValidationError, .invalidAddress)
    }
  }

  func testStoreRoundtripAndClear() throws {
    let defaults = makeDefaults()
    XCTAssertNil(AIPolishConfig.workersURLString(from: defaults))
    XCTAssertNil(AIPolishConfig.workersURL(from: defaults))

    AIPolishConfig.setWorkersURLString("  https://example.workers.dev  ", defaults: defaults)
    XCTAssertEqual(AIPolishConfig.workersURLString(from: defaults), "https://example.workers.dev")
    XCTAssertEqual(
      AIPolishConfig.workersURL(from: defaults)?.absoluteString,
      "https://example.workers.dev")

    // 非法地址存进去也读不出 URL（键盘端保持灰色）
    AIPolishConfig.setWorkersURLString("http://insecure.example", defaults: defaults)
    XCTAssertNil(AIPolishConfig.workersURL(from: defaults))

    // 空串等于清空
    AIPolishConfig.setWorkersURLString("   ", defaults: defaults)
    XCTAssertNil(AIPolishConfig.workersURLString(from: defaults))
  }

  func testReservedTokenStorage() {
    let defaults = makeDefaults()
    XCTAssertNil(AIPolishConfig.token(from: defaults))
    AIPolishConfig.setToken("  secret  ", defaults: defaults)
    XCTAssertEqual(AIPolishConfig.token(from: defaults), "secret")
    AIPolishConfig.setToken(nil, defaults: defaults)
    XCTAssertNil(AIPolishConfig.token(from: defaults))
    // 预留请求头名固定，模板 Worker 按此名校验
    XCTAssertEqual(AIPolishConfig.tokenHeaderName, "X-Hamster-AI-Token")
    XCTAssertEqual(AIPolishConfig.requestTimeout, 10)
  }
}
