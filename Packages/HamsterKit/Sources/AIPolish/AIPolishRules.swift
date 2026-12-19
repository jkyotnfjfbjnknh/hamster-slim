//
//  AIPolishRules.swift
//  HamsterKit
//
//  AI 润色纯逻辑规则（3.2.43 / 3.2.45 / 3.2.46）：地址校验、可见字符计数、
//  阈值、选区/全文选择策略、2000 字限制、选区与全文替换一致性、
//  请求/响应协议解析与完整人话错误映射。只 import Foundation，可在
//  Linux 下抽文件验证；本文件不含任何接口地址。
//

import Foundation

public enum AIPolishError: Error, Equatable {
  case notConfigured
  case invalidAddress
  case httpsRequired
  case notEnoughText
  case selectionTooLong
  case busy
  case timeout
  case network
  case rateLimited
  case unauthorized
  case server(Int)
  case badResponse
  case cancelled
}

extension AIPolishError: LocalizedError {
  public var errorDescription: String? {
    AIPolishRules.message(for: self)
  }
}

/// 取文来源（3.2.45）：有非空选区只润选区，否则走全文。
public enum AIPolishSource: Equatable {
  case selection
  case fullText
}

public enum AIPolishRules {
  /// 请求超时（秒）
  public static let requestTimeout: TimeInterval = 10
  /// 可见字符下限：必须严格大于该值
  public static let minimumVisibleCharacters = 10
  /// 选区润色上限（字）：2000 允许，超过即拒绝，不截断
  public static let maxSelectionCharacters = 2000
  /// 替换前发现文本变化时的提示
  public static let textChangedMessage = "文本已变化，未替换"
  /// 3.2.48/b58：选区疑似被宿主截断（首尾句双空格拼接）时的明确提示。
  public static let selectionTruncatedMessage = "选区可能不完整（疑似被系统截断），未发送；请取消选择后用 AI 键润色全文"

  // MARK: - 地址校验

  /// 校验用户填入的接口地址：trim 后必须能解析、必须是 https、必须有主机名。
  public static func validatedHTTPSURL(_ raw: String) throws -> URL {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
      throw AIPolishError.invalidAddress
    }
    guard scheme == "https" else {
      throw AIPolishError.httpsRequired
    }
    guard let host = url.host, !host.isEmpty else {
      throw AIPolishError.invalidAddress
    }
    return url
  }

  // MARK: - 可见字符计数与启用判定

  /// 按 Swift Character 计可见字符，排除空白与换行。
  public static func visibleCharacterCount(_ text: String) -> Int {
    text.filter { !$0.isWhitespace && !$0.isNewline }.count
  }

  // MARK: - 选区 / 全文选择策略与替换一致性（3.2.45）

  /// 取文策略：selectedText 非空用选区，无选区或空选区回退全文。
  public static func chooseSource(selectedText: String?) -> AIPolishSource {
    if let selectedText, !selectedText.isEmpty {
      return .selection
    }
    return .fullText
  }

  /// 启用判定用文本：选区非空用选区，否则用全文（光标前上下文）。
  /// 可见字符计数对选区同样生效。
  public static func gateText(selectedText: String?, fullText: String?) -> String {
    switch chooseSource(selectedText: selectedText) {
    case .selection: return selectedText ?? ""
    case .fullText: return fullText ?? ""
    }
  }

  /// 选区长度是否在上限内（含 2000 字）。
  public static func isSelectionWithinLimit(_ text: String) -> Bool {
    text.count <= maxSelectionCharacters
  }

  /// 3.2.48/b58：检测宿主截断的全选文本。真机 b57 坐实宿主会把首尾句
  /// 用连续空格拼接（中间句丢失）；命中时明确提示，不静默送残文。
  public static func isSelectionLikelyTruncated(_ text: String) -> Bool {
    guard text.contains("  ") || text.contains("　　") else { return false }
    let terminators: Set<Character> = ["。", "！", "？", "!", "?", "."]
    return text.contains { terminators.contains($0) }
  }

  /// 选区替换一致性：替换前重读的当前选区必须非空且与润色原文全等。
  public static func canReplaceSelection(original: String, currentSelection: String?) -> Bool {
    guard !original.isEmpty, let currentSelection else { return false }
    return currentSelection == original
  }

  /// 全文替换一致性（3.2.46）：宿主可能只给最后一句，不能拿 before==original
  /// 全等把多句全文一律挡掉；当前可见前文必须非空、不长于原文，且是捕获原文的后缀。
  public static func canReplaceFullText(original: String, visibleBefore: String?) -> Bool {
    guard !original.isEmpty, let visibleBefore, !visibleBefore.isEmpty else { return false }
    guard visibleBefore.count <= original.count else { return false }
    return original.hasSuffix(visibleBefore)
  }

  /// AI 键可用判定：完全访问 + 合法 https 地址 + 可见字符 > 10 + 空闲。
  public static func isEnabled(
    hasFullAccess: Bool,
    workerURL: URL?,
    text: String?,
    isBusy: Bool = false
  ) -> Bool {
    guard hasFullAccess, !isBusy, workerURL != nil, let text else { return false }
    return visibleCharacterCount(text) > minimumVisibleCharacters
  }

  // MARK: - 协议解析

  /// 请求体：{"text": "..."}
  public static func makeRequestBody(text: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["text": text])
  }

  /// 响应体：期望 {"result": "..."}，result 必须为非空字符串。
  public static func parseResult(from data: Data) throws -> String {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let result = object["result"] as? String,
          !result.isEmpty
    else {
      throw AIPolishError.badResponse
    }
    return result
  }

  // MARK: - 基础错误映射

  /// HTTP 状态码映射；2xx 返回 nil。
  public static func error(forHTTPStatus code: Int) -> AIPolishError? {
    switch code {
    case 200 ..< 300: return nil
    case 401, 403: return .unauthorized
    case 429: return .rateLimited
    case 500 ..< 600: return .server(code)
    default: return .badResponse
    }
  }

  /// 完整人话文案（3.2.46）：额度/频繁、繁忙、超时、鉴权、断网、地址问题、返回格式异常。
  public static func message(for error: AIPolishError) -> String {
    switch error {
    case .notConfigured: return "未填写接口地址，请到主 App「AI 润色」设置"
    case .invalidAddress: return "接口地址无效，请到主 App「AI 润色」检查"
    case .httpsRequired: return "接口地址必须使用 https"
    case .notEnoughText: return "文本太短，至少输入 11 个可见字符"
    case .selectionTooLong: return "选区超过 2000 字，请缩短选区后再试"
    case .busy: return "正在润色中"
    case .timeout: return "请求超时（10 秒），请重试"
    case .network: return "网络连接失败，请检查网络后重试"
    case .rateLimited: return "请求过于频繁或额度不足（429），请稍后重试"
    case .unauthorized: return "接口鉴权失败（401/403），请检查接口地址"
    case .server(let code): return "服务器繁忙（\(code)），请稍后重试"
    case .badResponse: return "返回格式异常，请检查接口"
    case .cancelled: return "已取消"
    }
  }

  public static func message(for error: Error) -> String {
    if let aiError = error as? AIPolishError {
      return message(for: aiError)
    }
    return "润色失败，请重试"
  }
}
