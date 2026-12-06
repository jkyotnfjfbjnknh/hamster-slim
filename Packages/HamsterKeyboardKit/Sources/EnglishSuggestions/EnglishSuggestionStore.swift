//
//  EnglishSuggestionStore.swift
//  HamsterKeyboardKit
//
//  3.2.18: 英文（字母）布局的前端联想状态。只在字母布局激活：
//  字母仍走 processByRIME: false 的直接上屏老路，本类只负责
//  「读光标前文 -> 查补全 -> 候选栏展示 -> 点选替换」，不纠错、
//  不在空格时自动替换。切走字母布局后候选清空、组件完全让位。
//
//  索引懒加载：扩展启动不预载，首次切到英文布局（warmUp）或首次
//  英文输入（update）时才从包内资源 english_words.txt 建索引。
//  词表 22,430 词、文本约 183 KB；解析后是两个并行 [String]
//  （原形 + 小写形），内存量级约 2-3 MB，远低于键盘扩展上限。
//  每次查询全表前缀扫描 + 命中集按（词长、字母序）排序取前 3，
//  命中集通常只有几十个词，单次耗时在毫秒内。
//

import Combine
import Foundation
import UIKit

public final class EnglishSuggestionStore: ObservableObject {
  /// 当前要展示的补全候选（最多 3 个），候选栏在字母布局下订阅它。
  @Published public private(set) var candidates: [CandidateSuggestion] = []

  /// 光标前正在输入的词（点选替换时按它的长度回删）。
  public private(set) var currentWord: String = ""

  private var index: EnglishCompletionIndex?
  private let indexProvider: () -> EnglishCompletionIndex?

  /// 刚点选上屏的词：在它被改动之前不再对它出联想，
  /// 免得上屏后立刻又弹出它自己的更长补全。
  private var suppressedWord: String?

  public init() {
    self.indexProvider = { EnglishSuggestionStore.loadBundledIndex() }
  }

  /// 测试用：注入现成索引（或 nil 模拟词表缺失）。
  init(index: EnglishCompletionIndex?) {
    self.index = index
    self.indexProvider = { index }
  }

  /// 首次切到英文布局时调用：提前把索引建好，首个按键不卡。
  public func warmUp() {
    _ = loadedIndex()
  }

  private func loadedIndex() -> EnglishCompletionIndex? {
    if let index = index { return index }
    index = indexProvider()
    return index
  }

  /// 文本变化后重算联想。contextAfterInput 开头紧跟字母说明光标
  /// 在词中间，不出联想；提取不到正在输入的词时清空。
  public func update(contextBeforeInput: String?, contextAfterInput: String?) {
    if let first = contextAfterInput?.first, first.isASCIILetter {
      clear()
      return
    }
    guard let word = EnglishWordIndex.currentWord(inContextBeforeInput: contextBeforeInput) else {
      clear()
      return
    }
    currentWord = word
    if let suppressedWord = suppressedWord {
      if suppressedWord == word {
        if !candidates.isEmpty { candidates = [] }
        return
      }
      self.suppressedWord = nil
    }
    guard let index = loadedIndex() else {
      if !candidates.isEmpty { candidates = [] }
      return
    }
    let results = index.completions(forTypedWord: word, limit: 3)
    candidates = results.enumerated().map { offset, text in
      CandidateSuggestion(index: offset, label: "", text: text, title: text)
    }
  }

  /// 清空联想（空格/标点后、退格删空、光标移动、切走布局时调用）。
  public func clear() {
    currentWord = ""
    if !candidates.isEmpty { candidates = [] }
  }

  /// 点选替换：删掉已打的部分词，换成所选词，不自动加空格。
  public func apply(_ candidate: CandidateSuggestion, to proxy: UITextDocumentProxy) {
    if !currentWord.isEmpty {
      proxy.deleteBackward(times: currentWord.count)
    }
    proxy.insertText(candidate.text)
    suppressedWord = candidate.text
    currentWord = candidate.text
    if !candidates.isEmpty { candidates = [] }
  }

  private static func loadBundledIndex() -> EnglishCompletionIndex? {
    guard let url = Bundle.module.url(forResource: "english_words", withExtension: "txt"),
          let text = try? String(contentsOf: url, encoding: .utf8)
    else { return nil }
    return EnglishCompletionIndex(wordlistText: text)
  }
}
