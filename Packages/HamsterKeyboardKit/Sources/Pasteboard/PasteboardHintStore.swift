//
//  PasteboardHintStore.swift
//  HamsterKeyboardKit
//
//  3.2.37: 粘贴板提示（预测栏展示前四字，点选上屏）。
//  - 键盘弹出时先比 UIPasteboard.general.changeCount，未变不读内容、不展示；
//    变了且内容非空才展示前四字符（超过四字符加 "..."）。
//  - 只把上次已提示过的 changeCount 存进 App Group UserDefaults（只存计数，
//    绝不持久化粘贴板内容）；首次安装/无记录时把当前 changeCount 记为已提示、不展示。
//  - 3.2.38: 只有成功读到文本并真正展示后才记 changeCount；被系统确认框打断、
//    用户拒绝或内容为空时不记，下次键盘弹出会重试展示。
//  - 点选粘贴项把全文上屏，随后该项消失；用户开始打字时让位。
//  - 不联网、不记录粘贴板内容；无完全访问权限时静默不展示。
//

import Combine
import Foundation
import HamsterKit
import UIKit

public final class PasteboardHintStore: ObservableObject {
  /// App Group UserDefaults 里只存「上次已提示过的 changeCount」的键。
  public static let lastChangeCountKey = "com.ihsiao.apps.Hamster.UserDefaults.pasteboardHintLastChangeCount"

  /// 预览最多展示的字符数（按 Swift Character 计）。
  public static let maxPreviewCharacters = 4

  /// 候选栏里的粘贴项（nil 表示当前不展示）。
  @Published public private(set) var hintCandidate: CandidateSuggestion?

  /// 粘贴板全文，只在内存里持有到本次提示结束，不落盘、不记录。
  public private(set) var fullText: String?

  private let defaults: UserDefaults

  public init(defaults: UserDefaults = .hamster) {
    self.defaults = defaults
  }

  /// 前四字符截取：超过四字符才追加 "..."，不足或正好四字符全显；空文本返回 nil。
  /// 按 Character 计（中文四字、英文/数字四字符；换行也按一个字符计）。
  public static func previewText(from text: String) -> String? {
    guard !text.isEmpty else { return nil }
    let prefix = String(text.prefix(maxPreviewCharacters))
    return text.count > maxPreviewCharacters ? prefix + "..." : prefix
  }

  /// 键盘弹出时调用。返回是否展示粘贴项。
  /// - Parameters:
  ///   - changeCount: `UIPasteboard.general.changeCount`
  ///   - hasFullAccess: 键盘扩展是否已获完全访问；没有则静默不读粘贴板
  ///   - readText: 读取粘贴板文本；只有确认是新复制且可读时才会被调用
  @discardableResult
  public func refreshForKeyboardAppearance(
    changeCount: Int,
    hasFullAccess: Bool,
    readText: () -> String?
  ) -> Bool {
    // 每次弹出重新开始：先清掉上一次弹出的残留提示。
    clearHint()

    guard let lastChangeCount = defaults.object(forKey: Self.lastChangeCountKey) as? Int else {
      // 首次安装/无记录：把当前 changeCount 记为已提示、不展示，
      // 避免把陈年粘贴板当新复制。
      defaults.set(changeCount, forKey: Self.lastChangeCountKey)
      return false
    }

    // 未变：不读内容、不展示（也避免反复触发系统粘贴横幅）。
    guard changeCount != lastChangeCount else { return false }

    // 无完全访问权限读不到粘贴板：静默不展示，不弹窗、不崩。
    guard hasFullAccess else { return false }

    // 读不到文本（被系统确认框打断、用户拒绝）或内容为空：不记 changeCount，
    // 下次键盘弹出时同一计数会重试展示。
    guard let text = readText(),
          let preview = Self.previewText(from: text) else { return false }

    fullText = text
    hintCandidate = CandidateSuggestion(
      index: -1,
      label: "",
      text: text,
      title: preview,
      isPasteboardHint: true
    )
    // 成功读到文本并真正展示后，才记下 changeCount（只存计数，绝不存内容）。
    defaults.set(changeCount, forKey: Self.lastChangeCountKey)
    return true
  }

  /// 3.2.66: 统一采集后直接展示提示（changeCount 记账与历史入库存由
  /// 控制器采集入口负责，本方法只管预览展示，不写 UserDefaults）。
  public func showHint(text: String) {
    clearHint()
    guard let preview = Self.previewText(from: text) else { return }
    fullText = text
    hintCandidate = CandidateSuggestion(
      index: -1,
      label: "",
      text: text,
      title: preview,
      isPasteboardHint: true
    )
  }

  /// 点选粘贴项：把粘贴板全文上屏，随后该项消失，候选栏恢复正常。
  public func selectHint(into proxy: UITextDocumentProxy) {
    guard let text = fullText else { return }
    proxy.insertText(text)
    clearHint()
  }

  /// 用户开始打字（或选了普通候选）时让位：本次弹出内不再回来。
  public func dismissHint() {
    guard hintCandidate != nil || fullText != nil else { return }
    clearHint()
  }

  private func clearHint() {
    if hintCandidate != nil { hintCandidate = nil }
    fullText = nil
  }
}
