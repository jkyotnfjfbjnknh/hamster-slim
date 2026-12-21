//
//  AIPolishStore.swift
//  HamsterKit
//
//  AI 润色接口地址的持久化（3.2.43）：存 App Group 共享 UserDefaults
//  （UserDefaults.hamster），主 App 写、键盘扩展读。地址只来自用户
//  在设置页的输入，本文件不含任何默认地址。
//

import Foundation

public enum AIPolishStore {
  private static let workerURLKey = "hamster.aiPolish.workerURL"

  /// 用户填入的接口地址原文（未填为 nil）。写入空串等于清空。
  public static var workerURLString: String? {
    get { UserDefaults.hamster.string(forKey: workerURLKey) }
    set {
      let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
      if let trimmed, !trimmed.isEmpty {
        UserDefaults.hamster.set(trimmed, forKey: workerURLKey)
      } else {
        UserDefaults.hamster.removeObject(forKey: workerURLKey)
      }
    }
  }

  /// 已校验的接口地址（https 合规才返回；未填或不合规为 nil）
  public static var workerURL: URL? {
    guard let raw = workerURLString, !raw.isEmpty else { return nil }
    return try? AIPolishRules.validatedHTTPSURL(raw)
  }
}
