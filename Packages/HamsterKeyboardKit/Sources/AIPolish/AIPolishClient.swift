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

public enum AIPolishClient {
  /// 发送润色请求。失败时抛出 AIPolishError（基础映射见 AIPolishRules）。
  public static func polish(text: String, workerURL: URL) async throws -> String {
    var request = URLRequest(url: workerURL)
    request.httpMethod = "POST"
    request.timeoutInterval = AIPolishRules.requestTimeout
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = try AIPolishRules.makeRequestBody(text: text)

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await URLSession.shared.data(for: request)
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
    }

    guard let http = response as? HTTPURLResponse else {
      throw AIPolishError.badResponse
    }
    if let error = AIPolishRules.error(forHTTPStatus: http.statusCode) {
      throw error
    }
    return try AIPolishRules.parseResult(from: data)
  }
}
