//
//  EnglishWordIndex.swift
//  HamsterKeyboardKit
//
//  3.2.18: 英文（字母）布局的前端联想词索引。纯逻辑、无 UIKit 依赖，
//  供 EnglishSuggestionStore 使用，也可独立单测。
//
//  词源：包内资源 english_words.txt，由 ci_scripts/build-english-wordlist.py
//  从与构建脚本同钉版的 rime-ice 源码生成（melt_eng 的 en + en_ext 词表）。
//  已核实：源词条不带可用权重、主表是字母序而非词频序，因此补全排序
//  用「词长升序、同长按字母序」——短补全绝大多数就是常用词。
//

import Foundation

/// 正在输入的英文词的大小写形态，联想结果按此跟随。
public enum EnglishCasePattern: Equatable {
  case lowercased
  case capitalized
  case uppercased
  /// 混合大小写（如 hEL、iPh）：无法推断，联想按词表原形展示。
  case mixed

  public init(word: String) {
    let letters = word.filter { $0.isASCIILetter }
    guard !letters.isEmpty else {
      self = .lowercased
      return
    }
    if letters.allSatisfy({ $0.isLowercase }) {
      self = .lowercased
    } else if letters.allSatisfy({ $0.isUppercase }) {
      self = letters.count == 1 ? .capitalized : .uppercased
    } else if let first = letters.first, first.isUppercase,
              letters.dropFirst().allSatisfy({ $0.isLowercase })
    {
      self = .capitalized
    } else {
      self = .mixed
    }
  }

  /// 把词表原形按本形态变换。
  public func apply(to canonical: String) -> String {
    switch self {
    case .lowercased, .mixed:
      return canonical
    case .uppercased:
      return canonical.uppercased()
    case .capitalized:
      guard let first = canonical.first else { return canonical }
      if first.isUppercase { return canonical }
      return first.uppercased() + String(canonical.dropFirst())
    }
  }
}

public extension Character {
  /// 英文词字符只认 ASCII 字母：Character.isLetter 对汉字也为真，
  /// 用它提取会把光标前的中文一并吞进「英文词」，故单独判。
  var isASCIILetter: Bool {
    guard let value = asciiValue else { return false }
    return (65 ... 90).contains(value) || (97 ... 122).contains(value)
  }
}

public enum EnglishWordIndex {
  /// 从光标前文提取「正在输入的词」：末尾由 ASCII 字母与撇号组成的
  /// 片段（撇号只算词内，如 don'），去掉打头的撇号；片段为空、或光标
  /// 前不是词字符时返回 nil。
  public static func currentWord(inContextBeforeInput context: String?) -> String? {
    guard let context = context, !context.isEmpty else { return nil }
    var word = ""
    for ch in context.reversed() {
      if ch.isASCIILetter || ch == "'" {
        word.insert(ch, at: word.startIndex)
      } else {
        break
      }
    }
    while word.hasPrefix("'") { word.removeFirst() }
    guard word.contains(where: { $0.isASCIILetter }) else { return nil }
    return word
  }
}

/// 前缀补全索引：词表按小写形匹配，结果按（词长、字母序）排序。
public final class EnglishCompletionIndex {
  /// 词表原形（展示用），与 lowercasedWords 一一对应。
  public let words: [String]
  private let lowercasedWords: [String]

  public init(words: [String]) {
    self.words = words
    self.lowercasedWords = words.map { $0.lowercased() }
  }

  /// 解析词表文本（一行一词，'#' 开头为注释行）。
  public convenience init(wordlistText: String) {
    let parsed = wordlistText.split(separator: "\n").compactMap { line -> String? in
      let word = line.trimmingCharacters(in: .whitespaces)
      guard !word.isEmpty, !word.hasPrefix("#") else { return nil }
      return word
    }
    self.init(words: parsed)
  }

  /// 给已输入的词找补全：不含与输入完全相同的词（已打完的不再建议），
  /// 按词长升序、同长按字母序，最多取 limit 个，并按输入的大小写形态变换。
  public func completions(forTypedWord typed: String, limit: Int = 3) -> [String] {
    guard limit > 0 else { return [] }
    let prefix = typed.lowercased()
    guard !prefix.isEmpty else { return [] }
    var matches: [(word: String, lower: String)] = []
    for (index, lower) in lowercasedWords.enumerated() {
      if lower.hasPrefix(prefix), lower != prefix {
        matches.append((words[index], lower))
      }
    }
    matches.sort {
      if $0.lower.count != $1.lower.count { return $0.lower.count < $1.lower.count }
      return $0.lower < $1.lower
    }
    let pattern = EnglishCasePattern(word: typed)
    return matches.prefix(limit).map { pattern.apply(to: $0.word) }
  }
}
