//
//  EnglishNextWordIndex.swift
//  HamsterKeyboardKit
//
//  3.2.35: 英文（字母）布局的下一个词预测。数据来自外挂词库包
//  build/english_bigrams.tsv（与 english_words.txt / nextword.tsv 同路），
//  由 ci_scripts/build-english-bigrams.py 从钉版的 Project Gutenberg
//  公版英文书统计生成。格式：每行 `词头\t下文1,下文2,...`，词头/下文
//  均为小写，下文按词频降序；`<s>` 词头表示句首候选。
//  旧词库包没有该文件时索引为空、预测为空、不崩，补全联想不受影响。
//  3.2.36: 前词精确词头缺失时按词头前缀回退（直上屏空格时词可能还没打全）。
//

import Foundation

/// 下一个词预测的触发上下文。
public struct EnglishNextWordTrigger: Equatable {
  /// 光标前一个完整英文词；句首时为 nil。
  public let previousWord: String?
  /// 是否处于句首（文首、空文、句末标点/换行之后）。
  public let isSentenceStart: Bool
  /// 前一个词是否全大写（用户开了大写锁/全大写输入），预测词跟随大写。
  public let isUppercase: Bool

  public init(previousWord: String?, isSentenceStart: Bool, isUppercase: Bool) {
    self.previousWord = previousWord
    self.isSentenceStart = isSentenceStart
    self.isUppercase = isUppercase
  }
}

/// 英文二元组下文索引：纯逻辑、无 UIKit 依赖。
public final class EnglishNextWordIndex {
  public static let sentenceStartKey = "<s>"

  private let table: [String: [String]]
  /// 词头按字母序排好，供前缀回退时按确定顺序合并（3.2.36）。
  private let sortedHeads: [String]

  public init(table: [String: [String]]) {
    var normalized: [String: [String]] = [:]
    for (key, values) in table {
      let lowerKey = key.lowercased()
      var cleaned: [String] = []
      for value in values {
        let lower = value.lowercased()
        if lower.isEmpty || cleaned.contains(lower) { continue }
        cleaned.append(lower)
      }
      if !cleaned.isEmpty { normalized[lowerKey] = cleaned }
    }
    self.table = normalized
    self.sortedHeads = normalized.keys.sorted()
  }

  /// 解析词库包里的 english_bigrams.tsv 文本；`#` 开头与无制表符的行忽略。
  public convenience init(text: String) {
    var parsed: [String: [String]] = [:]
    let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
    for rawLine in lines {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.isEmpty || line.hasPrefix("#") { continue }
      guard let tabIndex = line.firstIndex(of: "\t") else { continue }
      let head = String(line[line.startIndex ..< tabIndex])
        .trimmingCharacters(in: .whitespaces)
        .lowercased()
      let rest = String(line[line.index(after: tabIndex)...])
      if head.isEmpty || rest.isEmpty { continue }
      var words: [String] = []
      for piece in rest.split(separator: ",") {
        let word = piece.trimmingCharacters(in: .whitespaces).lowercased()
        if !word.isEmpty { words.append(word) }
      }
      if !words.isEmpty { parsed[head] = words }
    }
    self.init(table: parsed)
  }

  public var headCount: Int { table.count }

  /// 取 previousWord 之后的下文候选；previousWord 为 nil 时取句首候选。
  public func predictions(after previousWord: String?, limit: Int = 8) -> [String] {
    guard limit > 0 else { return [] }
    let key: String
    if let previousWord = previousWord, !previousWord.isEmpty {
      key = previousWord.lowercased()
    } else {
      key = Self.sentenceStartKey
    }
    if let words = table[key] {
      return Array(words.prefix(limit))
    }
    // 3.2.36: 前词没有精确词头时（如直上屏空格时只打了 "hel"，词头是 "hello"），
    // 按词头前缀回退，合并所有以该前缀开头的词条下文（词头字母序、去重）。
    var merged: [String] = []
    for head in sortedHeads where head.hasPrefix(key) {
      guard let words = table[head] else { continue }
      for word in words {
        if merged.contains(word) { continue }
        merged.append(word)
        if merged.count >= limit { break }
      }
      if merged.count >= limit { break }
    }
    return merged
  }

  // MARK: - 触发上下文

  /// 按光标前文判定是否进入下一个词预测：
  /// - 空文/纯空白/换行后/句末标点（. ! ?）加空白之后 → 句首；
  /// - 普通词后紧跟空白 → 以该词为词头；
  /// - 其他（正在打字、逗号等标点后、数字后、无尾随空白）→ nil。
  public static func trigger(inContextBeforeInput context: String?) -> EnglishNextWordTrigger? {
    guard let context = context, !context.isEmpty else {
      return EnglishNextWordTrigger(previousWord: nil, isSentenceStart: true, isUppercase: false)
    }
    guard let last = context.last, last.isWhitespace else { return nil }
    let trailingWhitespace = context.reversed().prefix(while: { character in character.isWhitespace })
    let hasNewline = trailingWhitespace.contains { character in character == "\n" || character == "\r" }
    let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return EnglishNextWordTrigger(previousWord: nil, isSentenceStart: true, isUppercase: false)
    }
    if hasNewline {
      return EnglishNextWordTrigger(previousWord: nil, isSentenceStart: true, isUppercase: false)
    }
    guard let lastNonSpace = trimmed.last else {
      return EnglishNextWordTrigger(previousWord: nil, isSentenceStart: true, isUppercase: false)
    }
    if lastNonSpace == "." || lastNonSpace == "!" || lastNonSpace == "?" {
      return EnglishNextWordTrigger(previousWord: nil, isSentenceStart: true, isUppercase: false)
    }
    if lastNonSpace.isASCIILetter || lastNonSpace == "'" {
      guard let previous = EnglishWordIndex.currentWord(inContextBeforeInput: trimmed) else {
        return nil
      }
      return trigger(afterWord: previous)
    }
    return nil
  }

  /// 点选上屏一个词后，以该词为词头继续预测。
  public static func trigger(afterWord word: String) -> EnglishNextWordTrigger {
    let letters = word.filter { $0.isASCIILetter }
    let isUppercase = letters.count > 1 && letters.allSatisfy { $0.isUppercase }
    return EnglishNextWordTrigger(previousWord: word, isSentenceStart: false, isUppercase: isUppercase)
  }

  // MARK: - 大小写

  /// 按触发上下文调整预测词大小写：句首首字母大写；全大写前词后全大写；
  /// 其余小写（代词 I 及其缩写始终大写）。
  public static func caseAdjusted(_ word: String, trigger: EnglishNextWordTrigger) -> String {
    let lower = word.lowercased()
    if trigger.isSentenceStart {
      return capitalizeFirst(lower)
    }
    if trigger.isUppercase {
      return lower.uppercased()
    }
    return lowercaseWithPronounI(lower)
  }

  private static func capitalizeFirst(_ word: String) -> String {
    let fixed = lowercaseWithPronounI(word)
    guard let first = fixed.first else { return fixed }
    let upperFirst = String(first).uppercased()
    let rest = String(fixed.dropFirst())
    return upperFirst + rest
  }

  private static func lowercaseWithPronounI(_ word: String) -> String {
    let lower = word.lowercased()
    if lower == "i" { return "I" }
    if lower.hasPrefix("i'") {
      return "I" + String(lower.dropFirst())
    }
    return lower
  }
}

/// 外挂英文二元组文件：按候选路径顺序取第一个存在的 english_bigrams.tsv，
/// 首次需要时载入；文件被词库包更新替换（mtime/大小变化）时自动重载。
/// 文件缺失（旧词库包没有该文件）返回 nil，预测为空、不崩。
public final class EnglishNextWordFile {
  private let candidateURLs: [URL]
  private var loadedURL: URL?
  private var loadedMtime: Date?
  private var loadedSize: Int64?
  private var loadAttempted = false
  private var cachedIndex: EnglishNextWordIndex?

  public init(candidateURLs: [URL]) {
    self.candidateURLs = candidateURLs
  }

  public func activeURL() -> URL? {
    candidateURLs.first { FileManager.default.fileExists(atPath: $0.path) }
  }

  public func reloadIfNeeded() -> EnglishNextWordIndex? {
    guard let url = activeURL() else {
      loadAttempted = true
      loadedURL = nil
      loadedMtime = nil
      loadedSize = nil
      cachedIndex = nil
      return nil
    }
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    let mtime = attrs?[.modificationDate] as? Date
    let size = (attrs?[.size] as? NSNumber)?.int64Value
    if loadAttempted, url == loadedURL, mtime == loadedMtime, size == loadedSize {
      return cachedIndex
    }
    loadAttempted = true
    loadedURL = url
    loadedMtime = mtime
    loadedSize = size
    guard let data = try? Data(contentsOf: url),
          let text = String(data: data, encoding: .utf8)
    else {
      cachedIndex = nil
      return nil
    }
    let index = EnglishNextWordIndex(text: text)
    cachedIndex = index.headCount == 0 ? nil : index
    return cachedIndex
  }
}
