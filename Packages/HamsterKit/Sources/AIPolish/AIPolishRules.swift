//
//  AIPolishRules.swift
//  HamsterKit
//
//  AI 润色纯逻辑规则：地址校验、中文校验、2000 字限制、剪贴板/旧选区/旧全文
//  来源策略、替换一致性、请求/响应协议解析与完整人话错误映射。
//  只 import Foundation，可在 Linux 下抽文件验证；本文件不含任何接口地址。
//

import Foundation

public enum AIPolishError: Error, Equatable {
  case notConfigured
  case invalidAddress
  case httpsRequired
  case fullAccessRequired
  case notEnoughText
  case chineseRequired
  case selectionTooLong
  case clipboardTooLong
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

/// 取文来源：新入口使用 .clipboard；旧选区/全文路径保留。
public enum AIPolishSource: Equatable {
  case selection
  case fullText
  case clipboard
}

public enum AIPolishRules {
  /// 请求超时（秒）
  public static let requestTimeout: TimeInterval = 10
  /// 旧可见字符下限常量保留，已不再作为门禁。
  public static let minimumVisibleCharacters = 10
  /// 选区润色上限（字）：2000 允许，超过即拒绝，不截断
  public static let maxSelectionCharacters = 2000
  /// 剪贴板润色上限（字）：2000 允许，超过即拒绝，不截断
  public static let maxClipboardCharacters = 2000
  /// 剪贴板没有文字时的提示
  public static let clipboardEmptyMessage = "剪贴板里没有文字，请先复制要润色的文本"
  /// 替换前发现文本变化时的提示
  public static let textChangedMessage = "文本已变化，未替换"
  /// 3.2.49/b59：选区疑似被宿主截断（首尾句双空格拼接）时的明确提示。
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

  // MARK: - 可见字符计数与中文校验

  /// 按 Swift Character 计可见字符，排除空白与换行。
  public static func visibleCharacterCount(_ text: String) -> Int {
    text.filter { !$0.isWhitespace && !$0.isNewline }.count
  }

  /// 低成本中文候选判断：至少包含一个汉字，允许英文、数字、日期等混排。
  public static func containsHanCharacter(_ text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
      switch scalar.value {
      case 0x3400 ... 0x4DBF,
           0x4E00 ... 0x9FFF,
           0xF900 ... 0xFAFF,
           0x20000 ... 0x2A6DF,
           0x2A700 ... 0x2B73F,
           0x2B740 ... 0x2B81F,
           0x2B820 ... 0x2CEAF,
           0x2CEB0 ... 0x2EBEF,
           0x2EBF0 ... 0x2EE5F,
           0x2F800 ... 0x2FA1F,
           0x30000 ... 0x3134F,
           0x31350 ... 0x323AF:
        return true
      default:
        return false
      }
    }
  }

  /// 只校验即将送往 Workers 的完整文本：保留中文校验，去掉字数下限。
  public static func validateRequestText(_ text: String) throws {
    guard containsHanCharacter(text) else {
      throw AIPolishError.chineseRequired
    }
  }

  // MARK: - 来源策略与替换一致性

  /// 旧取文策略：selectedText 非空用选区，无选区或空选区回退全文。
  public static func chooseSource(selectedText: String?) -> AIPolishSource {
    if let selectedText, !selectedText.isEmpty {
      return .selection
    }
    return .fullText
  }

  /// 旧启用判定用文本：选区非空用选区，否则用全文（光标前上下文）。
  public static func gateText(selectedText: String?, fullText: String?) -> String {
    switch chooseSource(selectedText: selectedText) {
    case .selection: return selectedText ?? ""
    case .fullText: return fullText ?? ""
    case .clipboard: return ""
    }
  }

  /// 旧选区长度是否在上限内（含 2000 字）。
  public static func isSelectionWithinLimit(_ text: String) -> Bool {
    text.count <= maxSelectionCharacters
  }

  /// 剪贴板长度是否在上限内（含 2000 字）。
  public static func isClipboardWithinLimit(_ text: String) -> Bool {
    text.count <= maxClipboardCharacters
  }

  /// 3.2.49/b59：检测宿主截断的全选文本。旧路径保留，新剪贴板入口不再使用。
  public static func isSelectionLikelyTruncated(_ text: String) -> Bool {
    guard text.contains("  ") || text.contains("　　") else { return false }
    let terminators: Set<Character> = ["。", "！", "？", "!", "?", "."]
    return text.contains { terminators.contains($0) }
  }

  /// 旧选区替换一致性：替换前重读的当前选区必须非空且与润色原文全等。
  public static func canReplaceSelection(original: String, currentSelection: String?) -> Bool {
    guard !original.isEmpty, let currentSelection else { return false }
    return currentSelection == original
  }

  /// 旧全文替换快速预检：宿主可能只给最后一句，可见后缀匹配不是删除的充分条件。
  public static func canReplaceFullText(original: String, visibleBefore: String?) -> Bool {
    guard !original.isEmpty, let visibleBefore, !visibleBefore.isEmpty else { return false }
    guard visibleBefore.count <= original.count else { return false }
    return original.hasSuffix(visibleBefore)
  }

  /// 旧全文替换最终校验：必须重新捕获完整原文，并核对文档、选区和光标两侧。
  public static func canCommitFullTextReplacement(
    original: String,
    recaptured: String,
    currentSelection: String?,
    visibleBefore: String?,
    expectedAfter: String,
    currentAfter: String,
    sameDocument: Bool
  ) -> Bool {
    guard sameDocument,
          currentSelection?.isEmpty ?? true,
          !original.isEmpty,
          original == recaptured,
          currentAfter == expectedAfter
    else { return false }
    return canReplaceFullText(original: original, visibleBefore: visibleBefore)
  }

  /// AI 键可用判定：完全访问 + 合法 https 地址 + 空闲。
  /// text 参数仅为兼容旧调用保留，不再参与长度门禁。
  public static func isEnabled(
    hasFullAccess: Bool,
    workerURL: URL?,
    text: String? = nil,
    isBusy: Bool = false
  ) -> Bool {
    _ = text
    guard hasFullAccess, !isBusy, workerURL != nil else { return false }
    return true
  }

  // MARK: - 协议解析

  /// 请求体：{"text": "..."}
  public static func makeRequestBody(text: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["text": text])
  }

  /// 响应体：拒绝空白、格式符和控制符组成的无正文结果。
  public static func parseResult(from data: Data) throws -> String {
    guard
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let result = object["result"] as? String,
      result.unicodeScalars.contains(where: { scalar in
        !scalar.properties.isWhitespace
          && scalar.properties.generalCategory != .format
          && scalar.properties.generalCategory != .control
      })
    else {
      throw AIPolishError.badResponse
    }
    // 不 trim 实际结果，保留有意义的缩进及段落换行。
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

  /// 完整人话文案：额度/频繁、繁忙、超时、鉴权、断网、地址问题、返回格式异常。
  public static func message(for error: AIPolishError) -> String {
    switch error {
    case .notConfigured: return "未填写接口地址，请到主 App「AI 润色」设置"
    case .invalidAddress: return "接口地址无效，请到主 App「AI 润色」检查"
    case .httpsRequired: return "接口地址必须使用 https"
    case .fullAccessRequired: return "请先为仓输入法开启完全访问"
    case .notEnoughText: return "文本太短，至少输入 11 个可见字符"
    case .chineseRequired: return "仅支持润色中文文本"
    case .selectionTooLong: return "选区超过 2000 字，请缩短选区后再试"
    case .clipboardTooLong: return "剪贴板内容超过 2000 字，请缩短后再试"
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