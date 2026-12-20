//
//  AIPolishClient.swift
//  HamsterKeyboardKit
//
//  AI 润色唯一联网代码（3.2.43）。地址来自主 App 设置页写入 App Group
//  的用户地址（AIPolishStore.workerURL），本文件零内置地址。
//  请求：POST {"text": "..."}；响应：期望 {"result": "..."}；超时 10 秒。
//

import Foundation
import HamsterKit

/// 禁止重定向：正文只发往用户配置的地址，服务端 3xx 不得把正文带去别处（Arena review 12）。
private final class AIPolishNoRedirectDelegate: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? {
    nil
  }
}

public enum AIPolishClient {
  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = AIPolishRules.requestTimeout
    configuration.timeoutIntervalForResource = AIPolishRules.requestTimeout
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.waitsForConnectivity = false
    return URLSession(
      configuration: configuration,
      delegate: AIPolishNoRedirectDelegate(),
      delegateQueue: nil)
  }()

  /// 发送润色请求。失败时抛出 AIPolishError（基础映射见 AIPolishRules）。
  public static func polish(text: String, workerURL: URL) async throws -> String {
    guard !Task.isCancelled else { throw AIPolishError.cancelled }
    let validatedURL = try AIPolishRules.validatedHTTPSURL(workerURL.absoluteString)
    try AIPolishRules.validateRequestText(text)

    var request = URLRequest(url: validatedURL)
    request.httpMethod = "POST"
    request.timeoutInterval = AIPolishRules.requestTimeout
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = try AIPolishRules.makeRequestBody(text: text)

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch is CancellationError {
      throw AIPolishError.cancelled
    } catch let error as URLError {
      switch error.code {
      case .timedOut:
        throw AIPolishError.timeout
      case .cancelled:
        throw AIPolishError.cancelled
      case .badURL, .unsupportedURL:
        throw AIPolishError.invalidAddress
      case .badServerResponse:
        throw AIPolishError.badResponse
      case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost,
           .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed,
           .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
           .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
        throw AIPolishError.network
      default:
        throw AIPolishError.network
      }
    } catch {
      throw AIPolishError.network
    }

    guard !Task.isCancelled else { throw AIPolishError.cancelled }
    guard let http = response as? HTTPURLResponse else {
      throw AIPolishError.badResponse
    }
    if let error = AIPolishRules.error(forHTTPStatus: http.statusCode) {
      throw error
    }
    // 限制后续 JSON 解析开销，不是下载阶段的硬性内存上限。
    guard data.count <= 256 * 1024 else {
      throw AIPolishError.badResponse
    }
    return try AIPolishRules.parseResult(from: data)
  }
}
