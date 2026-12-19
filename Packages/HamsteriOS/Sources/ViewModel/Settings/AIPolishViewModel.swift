//
//  AIPolishViewModel.swift
//  HamsteriOS
//
//  AI 润色设置页的状态持有者（3.2.43）。只管地址草稿与保存校验，
//  保存到 App Group；不内置任何地址。
//

import Foundation
import HamsterKit

final class AIPolishViewModel {
  /// 状态变化通知（主线程回调，页面据此重建）
  var onChange: (() -> Void)?

  /// 地址输入框草稿（页面重建不丢字）
  var addressDraft: String = AIPolishStore.workerURLString ?? ""

  /// 保存地址：空串清除，非空校验 https 合规后落盘。返回错误文案（nil = 成功）。
  func saveAddress() -> String? {
    let trimmed = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      AIPolishStore.workerURLString = nil
      addressDraft = ""
      onChange?()
      return nil
    }
    do {
      _ = try AIPolishRules.validatedHTTPSURL(trimmed)
    } catch {
      return AIPolishRules.message(for: error)
    }
    AIPolishStore.workerURLString = trimmed
    addressDraft = trimmed
    onChange?()
    return nil
  }
}
