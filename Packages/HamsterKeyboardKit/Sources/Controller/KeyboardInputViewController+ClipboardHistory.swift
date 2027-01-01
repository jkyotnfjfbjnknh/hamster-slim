//
//  KeyboardInputViewController+ClipboardHistory.swift
//  HamsterKeyboardKit
//
//  剪贴板历史（3.2.66）：液态玻璃九键底行「历史」键打开全键盘列表。
//  口径（DeepSeek 评估 + 监督者裁定）：
//  - 采集只在键盘弹出与打开历史列表时按 changeCount 补采；两次弹出之间
//    连续复制多份只能采到最后一份（iOS 机制，面板底部已说明）。
//  - 与粘贴板提示共用一次 changeCount 记账：入历史 + 候选栏前四字提示。
//  - 点行全文上屏、置顶、关面板；左滑删除彻底删：历史文件重写（删空删
//    文件）、不进软件备份与 iCloud 备份；被删内容若仍是系统粘贴板当前
//    内容，一并清空系统粘贴板并更新 changeCount 记账，防下次弹出重采。
//  - 组字中打开历史先把当前组字上屏，不把历史文本插进 marked text。
//  - 不联网、不打内容日志；无完全访问时不读粘贴板，已有历史照常展示。
//

import Foundation
import HamsterKit
import UIKit

extension KeyboardInputViewController {
  private var clipboardHistoryRootView: KeyboardRootView? {
    view.subviews.first { $0 is KeyboardRootView } as? KeyboardRootView
  }

  // MARK: - 统一采集

  /// 键盘弹出（showHint=true）与打开历史列表（showHint=false）共用。
  /// changeCount 未变不读内容；无完全访问/读不到/内容为空不记账，下次重试；
  /// 首次无记录只记当前 changeCount，不采陈年粘贴板。
  func captureClipboardIfNeeded(showHint: Bool) {
    guard !keyboardContext.isDoubaoStyleEnabled else { return }
    let pasteboard = UIPasteboard.general
    let defaults = UserDefaults.hamster
    let key = PasteboardHintStore.lastChangeCountKey

    guard let lastChangeCount = defaults.object(forKey: key) as? Int else {
      defaults.set(pasteboard.changeCount, forKey: key)
      if showHint { keyboardContext.pasteboardHintStore.dismissHint() }
      return
    }
    guard pasteboard.changeCount != lastChangeCount else {
      if showHint { keyboardContext.pasteboardHintStore.dismissHint() }
      return
    }
    guard hasFullAccess else { return }
    guard let text = pasteboard.string,
          PasteboardHintStore.previewText(from: text) != nil else { return }

    keyboardContext.clipboardHistoryStore.upsert(text)
    defaults.set(pasteboard.changeCount, forKey: key)
    if showHint {
      keyboardContext.pasteboardHintStore.showHint(text: text)
    } else {
      keyboardContext.pasteboardHintStore.dismissHint()
    }
  }

  // MARK: - 面板

  func handleClipboardHistoryTap() {
    // 组字中先上屏当前组字，再打开列表。
    if !rimeContext.userInputKey.isEmpty {
      if keyboardContext.enableEmbeddedInputMode {
        textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
      }
      if let commit = rimeContext.rimeContext?.commitTextPreview, !commit.isEmpty {
        textDocumentProxy.insertText(commit)
      }
      rimeContext.reset()
    }
    captureClipboardIfNeeded(showHint: false)
    presentClipboardHistoryPanel()
  }

  private func presentClipboardHistoryPanel() {
    guard let root = clipboardHistoryRootView else { return }
    let panel = ClipboardHistoryPanelView()
    panel.onClose = { [weak self] in self?.dismissClipboardHistoryPanel() }
    panel.onSelect = { [weak self] item in
      guard let self else { return }
      self.keyboardContext.pasteboardHintStore.dismissHint()
      self.textDocumentProxy.insertText(item.text)
      self.keyboardContext.clipboardHistoryStore.promote(item.text)
      self.dismissClipboardHistoryPanel()
    }
    panel.onDelete = { [weak self] item in
      self?.deleteClipboardHistoryItem(item)
    }
    root.showClipboardHistoryPanel(panel)
    panel.reload(
      items: keyboardContext.clipboardHistoryStore.items,
      hasFullAccess: hasFullAccess
    )
  }

  private func dismissClipboardHistoryPanel() {
    clipboardHistoryRootView?.hideClipboardHistoryPanel()
  }

  /// 键盘消失/切换时收起历史面板。
  func finishClipboardHistoryOnDisappear() {
    dismissClipboardHistoryPanel()
  }

  // MARK: - 彻底删除

  private func deleteClipboardHistoryItem(_ item: ClipboardHistoryItem) {
    keyboardContext.clipboardHistoryStore.delete(id: item.id)

    // 候选栏提示若正是被删内容，一并清掉内存引用。
    if keyboardContext.pasteboardHintStore.fullText == item.text {
      keyboardContext.pasteboardHintStore.dismissHint()
    }

    // 被删内容若仍是系统粘贴板当前内容，清掉粘贴板并更新记账，
    // 保证所有存储处都不留、且下次弹出不会被重新采回。
    guard hasFullAccess else { return }
    let pasteboard = UIPasteboard.general
    if pasteboard.string == item.text {
      pasteboard.items = []
      UserDefaults.hamster.set(
        pasteboard.changeCount,
        forKey: PasteboardHintStore.lastChangeCountKey
      )
    }
  }
}
