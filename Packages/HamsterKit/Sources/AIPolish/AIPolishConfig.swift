//
//  AIPolishConfig.swift
//  HamsterKit
//
//  3.2.43: AI 润色（九键液态玻璃底行 AI 键）的配置存取。
//  - Workers 地址由用户在设置页自己填写，存 App Group 共享 UserDefaults；
//    本文件不内置任何地址。
//  - 只接受 https 且带主机名的地址；未填或非法时键盘端 AI 键保持灰色。
//  - token 鉴权本版不做设置界面，但预留存储键与请求头位置：
//    UserDefaults 键 hamster.aiPolish.token → 请求头 X-Hamster-AI-Token。
//

import Foundation

public enum AIPolishConfig {
  /// App Group UserDefaults 里 Workers 地址的键。
  public static let workersURLKey = "hamster.aiPolish.workersURL"

  /// 预留：可选鉴权 token 的键（本版无设置入口，协议预留）。
  public static let tokenKey = "hamster.aiPolish.token"

  /// 预留：可选鉴权请求头名。
  public static let tokenHeaderName = "X-Hamster-AI-Token"

  /// 客户端超时（秒）。
  public static let requestTimeout: TimeInterval = 10

  public enum ValidationError: Error, LocalizedError, Equatable {
    case invalidAddress
    case httpsRequired

    public var errorDescription: String? {
      switch self {
      case .invalidAddress: return "地址无效"
      case .httpsRequired: return "只接受 https 地址"
      }
    }
  }

  /// 校验用户填入的 Workers 地址：必须能解析、必须是 https、必须有主机名。
  public static func validatedWorkersURL(_ raw: String) throws -> URL {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
      throw ValidationError.invalidAddress
    }
    guard scheme == "https" else {
      throw ValidationError.httpsRequired
    }
    guard let host = url.host, !host.isEmpty else {
      throw ValidationError.invalidAddress
    }
    return url
  }

  /// 用户填入的 Workers 地址原文（未填为 nil）。写入空串等于清空（AI 键休眠）。
  public static func workersURLString(from defaults: UserDefaults = .hamster) -> String? {
    defaults.string(forKey: workersURLKey)
  }

  public static func setWorkersURLString(_ raw: String?, defaults: UserDefaults = .hamster) {
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let trimmed, !trimmed.isEmpty {
      defaults.set(trimmed, forKey: workersURLKey)
    } else {
      defaults.removeObject(forKey: workersURLKey)
    }
  }

  /// 已校验的 Workers 地址（未填或不合规为 nil）。
  public static func workersURL(from defaults: UserDefaults = .hamster) -> URL? {
    guard let raw = workersURLString(from: defaults), !raw.isEmpty else { return nil }
    return try? validatedWorkersURL(raw)
  }

  /// 预留的可选 token（本版设置页不暴露）。
  public static func token(from defaults: UserDefaults = .hamster) -> String? {
    let value = defaults.string(forKey: tokenKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (value?.isEmpty ?? true) ? nil : value
  }

  public static func setToken(_ raw: String?, defaults: UserDefaults = .hamster) {
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let trimmed, !trimmed.isEmpty {
      defaults.set(trimmed, forKey: tokenKey)
    } else {
      defaults.removeObject(forKey: tokenKey)
    }
  }
}
