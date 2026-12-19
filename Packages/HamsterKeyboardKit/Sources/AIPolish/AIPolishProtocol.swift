//
//  AIPolishProtocol.swift
//  HamsterKeyboardKit
//
//  3.2.43: 九键 AI 润色的最小 HTTP 协议。
//  - 请求：POST JSON {"text": "..."}（可选请求头 X-Hamster-AI-Token，本版不设置）。
//  - 响应：{"result": "..."}；非 2xx 状态码按状态码/error 码映射成人话错误（3.2.46）。
//  - 超时 10 秒（URLRequest.timeoutInterval + URLSessionConfiguration）。
//  这是键盘扩展新增的唯一 AI 联网出口（DictUpdateService 只在主 App）。
//

import Foundation
import HamsterKit

public struct AIPolishRequestPayload: Codable, Equatable {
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
  case invalidAddress
  case invalidRequest
  case timeout
  case network(String)
  /// 3.2.46: 未单独归类的 HTTP 状态码；errorDescription 会给出人话说明 + 状态码。
  case server(Int)
  /// 3.2.46: 服务端明确/可推断的失败类型，界面直接显示具体原因。
  case quotaExceeded
  case serviceBusy
  case unauthorized
  case badRequest(String?)
  case invalidResponse
  case emptyResult
  case cancelled

  public var errorDescription: String? {
    switch self {
    case .notConfigured:
      return "未填写 AI 润色地址，请到主 App 设置里填写"
    case .invalidAddress:
      return "AI 润色地址不合法，请到主 App 设置里检查（需以 https:// 开头且带域名）"
    case .invalidRequest:
      return "请求无法构造，请检查 AI 润色地址"
    case .timeout:
      return "请求超时，请检查网络后重试"
    case .network(let message):
      return "网络不通：\(message)"
    case .server(let status):
      switch status {
      case 401, 403:
        return "鉴权失败（HTTP \(status)），请检查 AI 润色令牌设置"
      case 402, 429:
        return "AI 润色额度用尽或请求过于频繁（HTTP \(status)），请稍后再试"
      case 404:
        return "AI 润色地址不存在（HTTP 404），请检查主 App 里填写的地址"
      case 408, 504:
        return "请求超时（HTTP \(status)），请稍后再试"
      case 413, 422:
        return "文字太长或格式不被接受（HTTP \(status)），请缩短后重试"
      case 500 ... 599:
        return "服务繁忙或暂时出错（HTTP \(status)），请稍后再试"
      default:
        return "服务返回异常状态（HTTP \(status)），请稍后再试"
      }
    case .quotaExceeded:
      return "AI 润色额度用尽或请求过于频繁，请稍后再试"
    case .serviceBusy:
      return "服务繁忙，请稍后再试"
    case .unauthorized:
      return "鉴权失败，请检查 AI 润色令牌设置"
    case .badRequest(let detail):
      if let detail, !detail.isEmpty {
        return "请求有误：\(detail)"
      }
      return "请求内容有误，请检查后重试"
    case .invalidResponse:
      return "服务返回的内容无法解析，请稍后再试"
    case .emptyResult:
      return "服务返回了空结果，请稍后再试"
    case .cancelled:
      return "已取消"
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
      throw AIPolishError.invalidAddress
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

  /// 3.2.46: 服务端错误响应体（Workers 模板返回 {"error":"...","detail":"..."}）。
  private struct ServerErrorPayload: Decodable {
    let error: String?
    let detail: String?
  }

  /// 解析响应：先看状态码，再解 JSON 取 result 并去掉首尾空白；空结果视为失败。
  public static func parseResponse(data: Data, statusCode: Int) throws -> String {
    guard (200 ..< 300).contains(statusCode) else {
      let payload = try? JSONDecoder().decode(ServerErrorPayload.self, from: data)
      throw serverError(statusCode: statusCode, code: payload?.error)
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

  /// 3.2.46: 把 HTTP 状态码 + 服务端 error 码映射成人话错误。
  public static func serverError(statusCode: Int, code: String?) -> AIPolishError {
    let normalized = (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if normalized == "empty_result" { return .emptyResult }
    if normalized == "model_error" { return .serviceBusy }
    if statusCode == 401 || statusCode == 403 || normalized == "auth_failed" || normalized == "unauthorized" {
      return .unauthorized
    }
    if statusCode == 402 || statusCode == 429 ||
      normalized.contains("quota") || normalized.contains("rate_limit") ||
      normalized.contains("rate limit") || normalized.contains("insufficient") ||
      normalized.contains("credit") || normalized.contains("exhaust") {
      return .quotaExceeded
    }
    if statusCode == 408 || statusCode == 504 || normalized.contains("timeout") {
      return .timeout
    }
    if statusCode == 400 || statusCode == 405 || statusCode == 413 || statusCode == 422 {
      return .badRequest(humanDetail(forServerCode: normalized))
    }
    if (500 ... 599).contains(statusCode) {
      return .serviceBusy
    }
    return .server(statusCode)
  }

  private static func humanDetail(forServerCode code: String) -> String? {
    switch code {
    case "invalid_json": return "请求格式无效"
    case "empty_text": return "要润色的文字为空"
    case "method_not_allowed": return "请求方式不被支持"
    case "": return nil
    default: return "服务拒绝了请求（\(code)）"
    }
  }

  /// 把传输层错误映射成可展示的 AI 错误（3.2.46：都给出人话说明，不直接甩英文错误码）。
  public static func mapError(_ error: Error) -> AIPolishError {
    if let error = error as? AIPolishError { return error }
    if let urlError = error as? URLError {
      switch urlError.code {
      case .timedOut:
        return .timeout
      case .cancelled:
        return .cancelled
      case .notConnectedToInternet:
        return .network("当前没有网络连接，请检查网络后重试")
      case .networkConnectionLost:
        return .network("网络连接中断，请重试")
      case .cannotFindHost:
        return .network("找不到服务器，请检查 AI 润色地址")
      case .cannotConnectToHost:
        return .network("无法连接到服务器，请检查网络或地址")
      case .dnsLookupFailed:
        return .network("域名解析失败，请检查网络或地址")
      case .internationalRoamingOff:
        return .network("国际漫游已关闭，无法联网")
      case .dataNotAllowed:
        return .network("当前网络不允许联网")
      case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
           .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
        return .network("HTTPS 安全连接失败，请检查证书或地址")
      case .badServerResponse:
        return .network("服务器响应异常，请稍后再试")
      case .unsupportedURL:
        return .network("地址不受支持，请检查 AI 润色地址")
      case .userAuthenticationRequired:
        return .network("网络需要认证，请检查网络设置")
      default:
        return .network("网络请求失败（错误码 \(urlError.code.rawValue)），请稍后重试")
      }
    }
    return .network("网络请求失败：\(error.localizedDescription)")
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
