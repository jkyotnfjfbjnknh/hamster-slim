//
//  AIPolishProtocol.swift
//  HamsterKeyboardKit
//
//  3.2.43: 九键 AI 润色的最小 HTTP 协议。
//  - 请求：POST JSON {"text": "..."}（可选请求头 X-Hamster-AI-Token，本版不设置）。
//  - 响应：{"result": "..."}；非 2xx 状态码映射为 .server(status)。
//  - 超时 10 秒（URLRequest.timeoutInterval + URLSessionConfiguration）。
//  这是键盘扩展新增的唯一 AI 联网出口（DictUpdateService 只在主 App）。
//

import Foundation
import HamsterKit

public struct AIPolishRequestPayload: Encodable, Equatable {
  public let text: String

  public init(text: String) {
    self.text = text
  }
}

public struct AIPolishResponsePayload: Decodable, Equatable {
  public let result: String?

  public init(result: String?) {
    self.result = result
  }
}

public enum AIPolishError: Error, Equatable, LocalizedError {
  case notConfigured
  case invalidRequest
  case timeout
  case network(String)
  case server(Int)
  case invalidResponse
  case emptyResult
  case cancelled

  public var errorDescription: String? {
    switch self {
    case .notConfigured: return "未设置 AI 润色地址"
    case .invalidRequest: return "请求无法构造"
    case .timeout: return "请求超时"
    case .network(let message): return "网络错误：\(message)"
    case .server(let status): return "服务返回 HTTP \(status)"
    case .invalidResponse: return "返回内容无法解析"
    case .emptyResult: return "返回结果为空"
    case .cancelled: return "已取消"
    }
  }
}

public enum AIPolishProtocol {
  /// 与 AIPolishConfig.requestTimeout 保持同一口径：10 秒。
  public static let timeout: TimeInterval = AIPolishConfig.requestTimeout

  /// 构造 POST JSON 请求。token 非空时附带预留请求头 X-Hamster-AI-Token。
  public static func makeRequest(
    url: URL,
    text: String,
    token: String? = nil,
    timeout: TimeInterval = AIPolishProtocol.timeout
  ) throws -> URLRequest {
    guard let scheme = url.scheme?.lowercased(), scheme == "https", let host = url.host, !host.isEmpty else {
      throw AIPolishError.notConfigured
    }
    let body: Data
    do {
      body = try JSONEncoder().encode(AIPolishRequestPayload(text: text))
    } catch {
      throw AIPolishError.invalidRequest
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.httpBody = body
    request.timeoutInterval = timeout
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let token, !token.isEmpty {
      request.setValue(token, forHTTPHeaderField: AIPolishConfig.tokenHeaderName)
    }
    return request
  }

  /// 解析响应：先看状态码，再解 JSON 取 result 并去掉首尾空白；空结果视为失败。
  public static func parseResponse(data: Data, statusCode: Int) throws -> String {
    guard (200 ..< 300).contains(statusCode) else {
      throw AIPolishError.server(statusCode)
    }
    let payload: AIPolishResponsePayload
    do {
      payload = try JSONDecoder().decode(AIPolishResponsePayload.self, from: data)
    } catch {
      throw AIPolishError.invalidResponse
    }
    guard let result = payload.result?.trimmingCharacters(in: .whitespacesAndNewlines) else {
      throw AIPolishError.invalidResponse
    }
    guard !result.isEmpty else {
      throw AIPolishError.emptyResult
    }
    return result
  }

  /// 把传输层错误映射成可展示的 AI 错误。
  public static func mapError(_ error: Error) -> AIPolishError {
    if let error = error as? AIPolishError { return error }
    if let urlError = error as? URLError {
      switch urlError.code {
      case .timedOut: return .timeout
      case .cancelled: return .cancelled
      default: return .network(urlError.localizedDescription)
      }
    }
    return .network(error.localizedDescription)
  }
}

/// 传输层抽象：单测注入 stub，生产走 URLSession。
public protocol AIPolishTransport {
  func send(_ request: URLRequest) async throws -> (Data, URLResponse)
}

public struct URLSessionAIPolishTransport: AIPolishTransport {
  private let session: URLSession

  public init(session: URLSession? = nil) {
    if let session {
      self.session = session
    } else {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.timeoutIntervalForRequest = AIPolishConfig.requestTimeout
      configuration.timeoutIntervalForResource = AIPolishConfig.requestTimeout
      configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
      self.session = URLSession(configuration: configuration)
    }
  }

  public func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
    try await session.data(for: request)
  }
}
