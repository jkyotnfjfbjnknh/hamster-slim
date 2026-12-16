//
//  KeyboardLayoutPersistence.swift
//  HamsterKeyboardKit
//
//  3.2.39: 记住键盘消失时的布局（中文九键/英文26键/中文26键等），
//  下次弹出恢复。持久化在 App Group 的 UserDefaults（UserDefaults.hamster）。
//  首次安装没有记录时保持原配置默认（中文九宫格）。
//  编码用显式字符串而非依赖枚举 Codable 合成，兼容所有 KeyboardType 分支。
//

import Foundation
import HamsterKit

public enum KeyboardLayoutPersistence {
  /// App Group UserDefaults 里保存上次缩回时布局的键。
  public static let lastKeyboardTypeKey = "com.ihsiao.apps.Hamster.UserDefaults.lastKeyboardType"

  public static func encode(_ type: KeyboardType) -> String {
    switch type {
    case .alphabetic(let casing):
      return "alphabetic:\(casing.rawValue)"
    case .numeric:
      return "numeric"
    case .symbolic:
      return "symbolic"
    case .email:
      return "email"
    case .emojis:
      return "emojis"
    case .images:
      return "images"
    case .custom(let name, let casing):
      return "custom:\(casing.rawValue):\(name)"
    case .chinese(let casing):
      return "chinese:\(casing.rawValue)"
    case .chineseNumeric:
      return "chineseNumeric"
    case .chineseSymbolic:
      return "chineseSymbolic"
    case .chineseNineGrid:
      return "chineseNineGrid"
    case .numericNineGrid:
      return "numericNineGrid"
    case .classifySymbolic:
      return "classifySymbolic"
    case .classifySymbolicOfLight:
      return "classifySymbolicOfLight"
    }
  }

  public static func decode(_ raw: String) -> KeyboardType? {
    switch raw {
    case "numeric":
      return .numeric
    case "symbolic":
      return .symbolic
    case "email":
      return .email
    case "emojis":
      return .emojis
    case "images":
      return .images
    case "chineseNumeric":
      return .chineseNumeric
    case "chineseSymbolic":
      return .chineseSymbolic
    case "chineseNineGrid":
      return .chineseNineGrid
    case "numericNineGrid":
      return .numericNineGrid
    case "classifySymbolic":
      return .classifySymbolic
    case "classifySymbolicOfLight":
      return .classifySymbolicOfLight
    default:
      break
    }
    let parts: [String] = raw
      .split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
      .map(String.init)
    guard let kind: String = parts.first else { return nil }
    switch kind {
    case "alphabetic":
      guard parts.count == 2, let casing = KeyboardCase(rawValue: parts[1]) else { return nil }
      return .alphabetic(casing)
    case "chinese":
      guard parts.count == 2, let casing = KeyboardCase(rawValue: parts[1]) else { return nil }
      return .chinese(casing)
    case "custom":
      guard parts.count == 3,
            let casing = KeyboardCase(rawValue: parts[1]),
            !parts[2].isEmpty
      else { return nil }
      return .custom(named: parts[2], case: casing)
    default:
      return nil
    }
  }

  public static func save(_ type: KeyboardType, to defaults: UserDefaults = .hamster) {
    defaults.set(encode(type), forKey: lastKeyboardTypeKey)
  }

  public static func load(from defaults: UserDefaults = .hamster) -> KeyboardType? {
    guard let raw: String = defaults.string(forKey: lastKeyboardTypeKey) else { return nil }
    return decode(raw)
  }
}
