//
//  EnglishSuggestionStore.swift
//  HamsterKeyboardKit
//
//  3.2.18: 英文（字母）布局的前端联想状态。只在字母布局激活：
//  字母仍走 processByRIME: false 的直接上屏老路，本类只负责
//  「读光标前文 -> 查补全/下一个词预测 -> 候选栏展示 -> 点选替换」，不纠错、
//  不在空格时自动替换。切走字母布局后候选清空、组件完全让位。
//
//  3.2.35: 两种候选共用同一候选栏：
//  - 正在打词（光标前紧跟字母/撇号）→ 前缀补全（词表 build/english_words.txt）；
//  - 空格后/选词自动补空格后/句首 → 下一个词预测（二元组表 build/english_bigrams.tsv）。
//  预测词点选同样自动补空格，并立即按所点词链式给出下一轮预测；
//  继续打字或退格回到词中时自动切回补全联想。旧词库包缺二元组表时
//  预测为空、不崩，补全联想不受影响。
//  3.2.36: 前文删空时全部清空；前词未打全时按词头前缀回退预测。
//
//  索引懒加载：扩展启动不预载，首次切到英文布局（warmUp）或首次
//  英文输入（update）时才从外挂词库包的 build/ 建索引。
//  砖版包内零字库；词表随 DictUpdate 词库包下发（与 nextword.tsv 同路）。
//

import Combine
import Foundation
import UIKit

public final class EnglishSuggestionStore: ObservableObject {
  /// 单次补全最多返回/渲染的候选数（3.2.33：3 -> 30）。
  /// 收起态候选栏横向滚动一排，展开态纵向滚动显示更多；有上限避免
  /// 单字母前缀命中数千词时全量渲染拖垮键盘扩展内存。
  public static let maxCandidates = 30

  /// 单次下一个词预测最多返回/渲染的候选数（3.2.35）。
  public static let maxPredictionCandidates = 8

  /// 当前要展示的候选（补全或下一个词预测），候选栏在字母布局下订阅它。
  @Published public private(set) var candidates: [CandidateSuggestion] = []

  /// 光标前正在输入的词（点选替换时按它的长度回删）。
  public private(set) var currentWord: String = ""

  /// 当前候选是否为「下一个词预测」（false 表示前缀补全）。
  public private(set) var isPredictingNextWord: Bool = false

  /// 测试注入的固定索引（nil 表示模拟词表缺失）。
  private var fixedIndex: EnglishCompletionIndex?
  private let usesFixedIndex: Bool

  /// 测试注入的固定下一个词索引（nil 表示模拟二元组表缺失）。
  private var fixedNextWordIndex: EnglishNextWordIndex?
  private let usesFixedNextWordIndex: Bool

  /// 外挂词表文件（默认路径见 defaultWordlistURLs()）。
  private let wordListFile: EnglishWordListFile?

  /// 外挂英文二元组文件（默认路径见 defaultNextWordURLs()）。
  private let nextWordFile: EnglishNextWordFile?

  /// 刚点选上屏的词：在它被改动之前不再对它出补全联想，
  /// 免得上屏后立刻又弹出它自己的更长补全。
  private var suppressedWord: String?

  public init() {
    self.fixedIndex = nil
    self.usesFixedIndex = false
    self.wordListFile = EnglishWordListFile(candidateURLs: Self.defaultWordlistURLs())
    self.fixedNextWordIndex = nil
    self.usesFixedNextWordIndex = false
    self.nextWordFile = EnglishNextWordFile(candidateURLs: Self.defaultNextWordURLs())
  }

  /// 测试用：注入现成索引（或 nil 模拟词表缺失）。
  init(index: EnglishCompletionIndex?, nextWordIndex: EnglishNextWordIndex? = nil) {
    self.fixedIndex = index
    self.usesFixedIndex = true
    self.wordListFile = nil
    self.fixedNextWordIndex = nextWordIndex
    self.usesFixedNextWordIndex = true
    self.nextWordFile = nil
  }

  /// 测试用：从给定词表/二元组文件路径读取（可验重载与旧包缺文件）。
  init(wordlistURLs: [URL], nextWordURLs: [URL] = []) {
    self.fixedIndex = nil
    self.usesFixedIndex = false
    self.wordListFile = EnglishWordListFile(candidateURLs: wordlistURLs)
    self.fixedNextWordIndex = nil
    self.usesFixedNextWordIndex = false
    self.nextWordFile = EnglishNextWordFile(candidateURLs: nextWordURLs)
  }

  /// 词表候选路径：组 Rime/build 优先，其次组 SharedSupport/build、
  /// 键盘沙盒 Rime/build（无完全访问时的同步落点）、沙盒 SharedSupport/build。
  static func defaultWordlistURLs() -> [URL] {
    [
      FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_words.txt"),
      FileManager.appGroupSharedSupportDirectoryURL.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_words.txt"),
      FileManager.sandboxUserDataDirectory.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_words.txt"),
      FileManager.sandboxSharedSupportDirectory.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_words.txt"),
    ]
  }

  /// 英文二元组表候选路径（与词表同目录、同优先级）。
  static func defaultNextWordURLs() -> [URL] {
    [
      FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_bigrams.tsv"),
      FileManager.appGroupSharedSupportDirectoryURL.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_bigrams.tsv"),
      FileManager.sandboxUserDataDirectory.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_bigrams.tsv"),
      FileManager.sandboxSharedSupportDirectory.appendingPathComponent("build", isDirectory: true)
        .appendingPathComponent("english_bigrams.tsv"),
    ]
  }

  /// 首次切到英文布局时调用：提前把两个索引建好，首个按键不卡。
  public func warmUp() {
    _ = loadedIndex()
    _ = loadedNextWordIndex()
  }

  private func loadedIndex() -> EnglishCompletionIndex? {
    if usesFixedIndex { return fixedIndex }
    return wordListFile?.reloadIfNeeded()
  }

  private func loadedNextWordIndex() -> EnglishNextWordIndex? {
    if usesFixedNextWordIndex { return fixedNextWordIndex }
    return nextWordFile?.reloadIfNeeded()
  }

  /// 文本变化后重算候选。contextAfterInput 开头紧跟字母说明光标
  /// 在词中间，不出任何候选；否则优先按正在输入的词出补全，
  /// 没有正在输入的词时按空格后/句首出下一个词预测。
  public func update(contextBeforeInput: String?, contextAfterInput: String?) {
    if let first = contextAfterInput?.first, first.isASCIILetter {
      clear()
      return
    }
    // 3.2.36: 退格删到空（前文为 nil 或空串）时全部清空，不出句首预测。
    let beforeInput: String = contextBeforeInput ?? ""
    if beforeInput.isEmpty {
      clear()
      return
    }
    if let word = EnglishWordIndex.currentWord(inContextBeforeInput: contextBeforeInput) {
      updateCompletions(for: word)
      return
    }
    currentWord = ""
    guard let trigger = EnglishNextWordIndex.trigger(inContextBeforeInput: contextBeforeInput) else {
      clearPredictionCandidates()
      return
    }
    updatePredictions(for: trigger)
  }

  private func updateCompletions(for word: String) {
    currentWord = word
    isPredictingNextWord = false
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
    let results = index.completions(forTypedWord: word, limit: Self.maxCandidates)
    candidates = results.enumerated().map { offset, text in
      CandidateSuggestion(index: offset, label: "", text: text, title: text)
    }
  }

  private func updatePredictions(for trigger: EnglishNextWordTrigger) {
    guard let index = loadedNextWordIndex() else {
      clearPredictionCandidates()
      return
    }
    let words = index.predictions(after: trigger.previousWord, limit: Self.maxPredictionCandidates)
    if words.isEmpty {
      clearPredictionCandidates()
      return
    }
    let adjusted = words.map { word -> String in
      EnglishNextWordIndex.caseAdjusted(word, trigger: trigger)
    }
    isPredictingNextWord = true
    candidates = adjusted.enumerated().map { offset, text in
      CandidateSuggestion(index: offset, label: "", text: text, title: text)
    }
  }

  private func clearPredictionCandidates() {
    isPredictingNextWord = false
    if !candidates.isEmpty { candidates = [] }
  }

  /// 清空联想（标点后、退格删空、光标移动、切走布局时调用）。
  public func clear() {
    currentWord = ""
    isPredictingNextWord = false
    if !candidates.isEmpty { candidates = [] }
  }

  /// 点选上屏：补全候选先删掉已打的部分词；预测候选没有部分词可删。
  /// 两种候选都在词后补一个空格（系统英文键盘行为），随后立即以所上屏
  /// 词为词头链式给出下一个词预测。连续选词时每次只补一个空格，不叠双空格。
  public func apply(_ candidate: CandidateSuggestion, to proxy: UITextDocumentProxy) {
    if !currentWord.isEmpty {
      proxy.deleteBackward(times: currentWord.count)
    }
    proxy.insertText(candidate.text + " ")
    suppressedWord = candidate.text
    currentWord = ""
    let trigger = EnglishNextWordIndex.trigger(afterWord: candidate.text)
    updatePredictions(for: trigger)
  }
}
