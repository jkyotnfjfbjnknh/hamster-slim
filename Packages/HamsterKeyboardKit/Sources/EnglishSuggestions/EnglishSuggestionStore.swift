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
//  3.2.39: 英文词频学习（EnglishLearningStore，App Group 本地 JSON）：
//  点选候选/直打完整词按空格上屏记词与相邻词对；补全里学过的词按频次靠前，
//  下一词预测里学到的词对按次数排最前、再由静态二元组表补齐。
//
//  索引懒加载：扩展启动不预载，首次切到英文布局（warmUp）或首次
//  英文输入（update）时才从外挂词库包的 build/ 建索引。
//  砖版包内零字库；词表随 DictUpdate 词库包下发（与 nextword.tsv 同路）。
//

import Combine
import Foundation
import HamsterKit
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

  /// 3.2.39: 英文词频/词对学习表（App Group 本地 JSON，只存词与计数）。
  private let learningStore: EnglishLearningStore

  /// 最近一次记过的完整词签名：同一上下文（如重复刷新、apply 后的
  /// textDidChange）不重复计数；前文删空后清掉，重新输入同一词可再记。
  private var lastLearnedCompletionSignature: String?

  public init() {
    self.fixedIndex = nil
    self.usesFixedIndex = false
    self.wordListFile = EnglishWordListFile(candidateURLs: Self.defaultWordlistURLs())
    self.fixedNextWordIndex = nil
    self.usesFixedNextWordIndex = false
    self.nextWordFile = EnglishNextWordFile(candidateURLs: Self.defaultNextWordURLs())
    self.learningStore = EnglishLearningStore(storeURL: Self.defaultLearningURL())
  }

  /// 测试用：注入现成索引（或 nil 模拟词表缺失）。默认学习表纯内存，避免测试互相污染。
  init(
    index: EnglishCompletionIndex?,
    nextWordIndex: EnglishNextWordIndex? = nil,
    learningStore: EnglishLearningStore? = nil
  ) {
    self.fixedIndex = index
    self.usesFixedIndex = true
    self.wordListFile = nil
    self.fixedNextWordIndex = nextWordIndex
    self.usesFixedNextWordIndex = true
    self.nextWordFile = nil
    self.learningStore = learningStore ?? EnglishLearningStore(storeURL: nil)
  }

  /// 测试用：从给定词表/二元组文件路径读取（可验重载与旧包缺文件）。
  init(wordlistURLs: [URL], nextWordURLs: [URL] = [], learningURL: URL? = nil) {
    self.fixedIndex = nil
    self.usesFixedIndex = false
    self.wordListFile = EnglishWordListFile(candidateURLs: wordlistURLs)
    self.fixedNextWordIndex = nil
    self.usesFixedNextWordIndex = false
    self.nextWordFile = EnglishNextWordFile(candidateURLs: nextWordURLs)
    self.learningStore = EnglishLearningStore(storeURL: learningURL)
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

  /// 英文学习表落盘位置（与中文 next_word_learned.json 同口径：App Group 根目录）。
  static func defaultLearningURL() -> URL? {
    return AppGroupResolver.resolvedGroupURL?.appendingPathComponent("english_learned.json")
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
    let beforeInput: String = contextBeforeInput ?? ""
    // 3.2.39: 直打完整词后按空格/换行上屏也要学词与词对。
    learnFromCompletedWordIfNeeded(
      contextBeforeInput: beforeInput,
      contextAfterInput: contextAfterInput)
    if let first = contextAfterInput?.first, first.isASCIILetter {
      clear()
      return
    }
    // 3.2.36: 退格删到空（前文为 nil 或空串）时全部清空，不出句首预测。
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
    let results: [String] = index.completions(
      forTypedWord: word,
      limit: Self.maxCandidates,
      learnedWordCounts: learningStore.allWordCounts)
    candidates = results.enumerated().map { offset, text in
      CandidateSuggestion(index: offset, label: "", text: text, title: text)
    }
  }

  private func updatePredictions(for trigger: EnglishNextWordTrigger) {
    let learnedWords: [String] = learningStore.predictions(
      after: trigger.previousWord,
      limit: Self.maxPredictionCandidates)
    let staticWords: [String] = loadedNextWordIndex()?.predictions(
      after: trigger.previousWord,
      limit: Self.maxPredictionCandidates) ?? []
    var merged: [String] = []
    for word in learnedWords + staticWords {
      let lower: String = word.lowercased()
      if merged.contains(lower) { continue }
      merged.append(lower)
      if merged.count >= Self.maxPredictionCandidates { break }
    }
    if merged.isEmpty {
      clearPredictionCandidates()
      return
    }
    let adjusted: [String] = merged.map { word -> String in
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
  /// 3.2.39: 点选时记选词频次与相邻词对频次。
  public func apply(_ candidate: CandidateSuggestion, to proxy: UITextDocumentProxy) {
    let contextBefore: String = proxy.documentContextBeforeInput ?? ""
    var baseContext: String = contextBefore
    if !currentWord.isEmpty, contextBefore.hasSuffix(currentWord) {
      baseContext = String(contextBefore.dropLast(currentWord.count))
    }
    let previous: String? = Self.lastWord(in: baseContext)
    if !currentWord.isEmpty {
      proxy.deleteBackward(times: currentWord.count)
    }
    proxy.insertText(candidate.text + " ")
    learningStore.recordWord(candidate.text)
    if let previous: String = previous {
      learningStore.recordPair(previous: previous, next: candidate.text)
    }
    let postContext: String = baseContext + candidate.text + " "
    lastLearnedCompletionSignature = Self.completionSignature(
      trimmedContext: Self.trimTrailingWhitespace(postContext),
      word: candidate.text)
    suppressedWord = candidate.text
    currentWord = ""
    let trigger = EnglishNextWordIndex.trigger(afterWord: candidate.text)
    updatePredictions(for: trigger)
  }

  // MARK: - 3.2.39 学习

  /// 供控制器在直打空格/换行前调用：此刻前文末尾是刚打完的完整词。
  public func learnCommittedWord(inContextBeforeInput context: String?) {
    let rawContext: String = context ?? ""
    guard let trimmed: String = Self.trimTrailingWhitespaceIfNeeded(rawContext) else { return }
    recordCompletedWord(trimmedContext: trimmed)
  }

  /// 现有前文只是播种（弹出/移动光标/切布局）时调用：记下签名但不学习，
  /// 避免把输入框里本来就有的旧词当成本次上屏。
  public func primeLearningContext(_ contextBeforeInput: String?) {
    let context: String = contextBeforeInput ?? ""
    let trimmed: String = Self.trimTrailingWhitespace(context)
    guard !trimmed.isEmpty,
          let word: String = EnglishWordIndex.currentWord(inContextBeforeInput: trimmed)
    else {
      lastLearnedCompletionSignature = nil
      return
    }
    lastLearnedCompletionSignature = Self.completionSignature(trimmedContext: trimmed, word: word)
  }

  private func learnFromCompletedWordIfNeeded(
    contextBeforeInput: String,
    contextAfterInput: String?
  ) {
    if contextBeforeInput.isEmpty {
      lastLearnedCompletionSignature = nil
      return
    }
    guard (contextAfterInput ?? "").isEmpty else { return }
    guard let last: Character = contextBeforeInput.last, last.isWhitespace else { return }
    let trimmed: String = Self.trimTrailingWhitespace(contextBeforeInput)
    guard !trimmed.isEmpty else { return }
    recordCompletedWord(trimmedContext: trimmed)
  }

  private func recordCompletedWord(trimmedContext: String) {
    guard let word: String = EnglishWordIndex.currentWord(inContextBeforeInput: trimmedContext) else { return }
    let signature: String = Self.completionSignature(trimmedContext: trimmedContext, word: word)
    if signature == lastLearnedCompletionSignature { return }
    lastLearnedCompletionSignature = signature
    learningStore.recordWord(word)
    let beforeWord: String = String(trimmedContext.dropLast(word.count))
    if let previous: String = Self.lastWord(in: beforeWord) {
      learningStore.recordPair(previous: previous, next: word)
    }
  }

  private static func completionSignature(trimmedContext: String, word: String) -> String {
    return trimmedContext + "\u{1}" + word.lowercased()
  }

  private static func trimTrailingWhitespace(_ text: String) -> String {
    var end: String.Index = text.endIndex
    while end > text.startIndex {
      let before: String.Index = text.index(before: end)
      if text[before].isWhitespace {
        end = before
      } else {
        break
      }
    }
    return String(text[..<end])
  }

  private static func trimTrailingWhitespaceIfNeeded(_ text: String) -> String? {
    let trimmed: String = trimTrailingWhitespace(text)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func lastWord(in context: String) -> String? {
    let trimmed: String = context.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return EnglishWordIndex.currentWord(inContextBeforeInput: trimmed)
  }
}
