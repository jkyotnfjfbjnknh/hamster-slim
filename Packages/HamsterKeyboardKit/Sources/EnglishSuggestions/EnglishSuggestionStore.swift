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
//  英文输入（update）时才从外挂词库包的 build/english_words.txt 建索引。
//  砖版包内零字库；词表随 DictUpdate 词库包下发（与 nextword.tsv 同路），
//  旧词库包没有该文件时联想为空、不崩。词表 22,430 词、文本约 183 KB；
//  解析后是两个并行 [String]（原形 + 小写形），内存量级约 2-3 MB，
//  远低于键盘扩展上限。每次查询全表前缀扫描 + 命中集按（词长、字母序）
//  排序取前 maxCandidates（30）个，命中集通常只有几十个词，单次耗时在毫秒内。
//

import Combine
import Foundation
import UIKit

public final class EnglishSuggestionStore: ObservableObject {
  /// 单次补全最多返回/渲染的候选数（3.2.33：3 -> 30）。
  /// 收起态候选栏横向滚动一排，展开态纵向滚动显示更多；有上限避免
  /// 单字母前缀命中数千词时全量渲染拖垮键盘扩展内存。
  public static let maxCandidates = 30

  /// 当前要展示的补全候选（最多 maxCandidates 个），候选栏在字母布局下订阅它。
  @Published public private(set) var candidates: [CandidateSuggestion] = []

  /// 光标前正在输入的词（点选替换时按它的长度回删）。
  public private(set) var currentWord: String = ""

  /// 测试注入的固定索引（nil 表示模拟词表缺失）。
  private var fixedIndex: EnglishCompletionIndex?
  private let usesFixedIndex: Bool

  /// 外挂词表文件（默认路径见 defaultWordlistURLs()）。
  private let wordListFile: EnglishWordListFile?

  /// 刚点选上屏的词：在它被改动之前不再对它出联想，
  /// 免得上屏后立刻又弹出它自己的更长补全。
  private var suppressedWord: String?

  public init() {
    self.fixedIndex = nil
    self.usesFixedIndex = false
    self.wordListFile = EnglishWordListFile(candidateURLs: Self.defaultWordlistURLs())
  }

  /// 测试用：注入现成索引（或 nil 模拟词表缺失）。
  init(index: EnglishCompletionIndex?) {
    self.fixedIndex = index
    self.usesFixedIndex = true
    self.wordListFile = nil
  }

  /// 测试用：从给定词表文件路径读取（可验重载与旧包缺文件）。
  init(wordlistURLs: [URL]) {
    self.fixedIndex = nil
    self.usesFixedIndex = false
    self.wordListFile = EnglishWordListFile(candidateURLs: wordlistURLs)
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

  /// 首次切到英文布局时调用：提前把索引建好，首个按键不卡。
  public func warmUp() {
    _ = loadedIndex()
  }

  private func loadedIndex() -> EnglishCompletionIndex? {
    if usesFixedIndex { return fixedIndex }
    return wordListFile?.reloadIfNeeded()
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
    let results = index.completions(forTypedWord: word, limit: Self.maxCandidates)
    candidates = results.enumerated().map { offset, text in
      CandidateSuggestion(index: offset, label: "", text: text, title: text)
    }
  }

  /// 清空联想（空格/标点后、退格删空、光标移动、切走布局时调用）。
  public func clear() {
    currentWord = ""
    if !candidates.isEmpty { candidates = [] }
  }

  /// 点选替换：删掉已打的部分词，换成所选词，并在词后补一个空格
  /// （系统英文键盘行为）。空格后当前词结束，候选清空；下次输入再从
  /// 新词开头算起。连续选词时每次只在所选词后补一个空格，不叠双空格。
  public func apply(_ candidate: CandidateSuggestion, to proxy: UITextDocumentProxy) {
    if !currentWord.isEmpty {
      proxy.deleteBackward(times: currentWord.count)
    }
    proxy.insertText(candidate.text + " ")
    suppressedWord = candidate.text
    currentWord = ""
    if !candidates.isEmpty { candidates = [] }
  }
}
