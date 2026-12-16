//
//  EnglishLearningStore.swift
//  HamsterKeyboardKit
//
//  3.2.39: 英文词频学习（参照中文九键 NextWordPredictor 的本地学习路子）。
//  - 记录：点选补全/下一词预测、直打完整词按空格上屏时记词频；
//    英文词上屏并形成相邻词对时记词对频次。
//  - 存储：App Group 本地 JSON（english_learned.json），只存小写词与计数，
//    不联网、不外传；词数、词头数、每词头下字数均设上限并按次数淘汰。
//  - 查询：补全排序用词频；下一词预测先给学到的词对（次数降序），
//    再由静态二元组表补齐。
//

import Foundation

public final class EnglishLearningStore {
  /// 词频表最多保留的词数（超出按次数从低到高淘汰，同次按字母序淘汰末尾）。
  public static let maxWords: Int = 500

  /// 词对表最多保留的词头数。
  public static let maxPairHeads: Int = 400

  /// 每个词头最多保留的下文数。
  public static let maxNextPerHead: Int = 12

  private struct Payload: Codable {
    var words: [String: Int]
    var pairs: [String: [String: Int]]
  }

  private var wordCounts: [String: Int] = [:]
  private var pairCounts: [String: [String: Int]] = [:]
  private let storeURL: URL?
  private let maxWords: Int
  private let maxPairHeads: Int
  private let maxNextPerHead: Int
  private var dirty: Bool = false

  /// storeURL 为 nil 时纯内存（测试用）。
  public init(
    storeURL: URL?,
    maxWords: Int = EnglishLearningStore.maxWords,
    maxPairHeads: Int = EnglishLearningStore.maxPairHeads,
    maxNextPerHead: Int = EnglishLearningStore.maxNextPerHead
  ) {
    self.storeURL = storeURL
    self.maxWords = maxWords
    self.maxPairHeads = maxPairHeads
    self.maxNextPerHead = maxNextPerHead
    load()
  }

  // MARK: - 规范化

  /// 英文词归一：去首尾空白、转小写；只接受 ASCII 字母与撇号，且至少一个字母。
  public static func normalizedWord(_ word: String) -> String? {
    let trimmed: String = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return nil }
    var hasLetter: Bool = false
    for ch in trimmed {
      if ch.isASCIILetter {
        hasLetter = true
      } else if ch == "'" {
        continue
      } else {
        return nil
      }
    }
    guard hasLetter else { return nil }
    return trimmed
  }

  // MARK: - 查询

  /// 补全排序用：全部已学词的频次（键为小写词）。
  public var allWordCounts: [String: Int] {
    return wordCounts
  }

  public func wordCount(for word: String) -> Int {
    guard let normalized: String = Self.normalizedWord(word) else { return 0 }
    return wordCounts[normalized] ?? 0
  }

  public func pairCount(previous: String, next: String) -> Int {
    guard let head: String = Self.normalizedWord(previous),
          let tail: String = Self.normalizedWord(next)
    else { return 0 }
    return pairCounts[head]?[tail] ?? 0
  }

  /// 学到的下一词预测：按次数降序，同次按字母序；无精确词头时按词头前缀回退。
  /// 句首（previousWord 为 nil）没有相邻词对，返回空。
  public func predictions(after previousWord: String?, limit: Int) -> [String] {
    guard limit > 0,
          let previousWord: String = previousWord,
          let normalizedPrevious: String = Self.normalizedWord(previousWord)
    else { return [] }

    var headKeys: [String] = []
    if pairCounts[normalizedPrevious] != nil {
      headKeys.append(normalizedPrevious)
    } else {
      let matching: [String] = pairCounts.keys
        .filter { $0.hasPrefix(normalizedPrevious) }
        .sorted()
      headKeys.append(contentsOf: matching)
    }
    guard !headKeys.isEmpty else { return [] }

    var mergedCounts: [String: Int] = [:]
    for head in headKeys {
      guard let counts: [String: Int] = pairCounts[head] else { continue }
      for entry in counts {
        let current: Int = mergedCounts[entry.key] ?? 0
        if entry.value > current {
          mergedCounts[entry.key] = entry.value
        }
      }
    }
    let sorted: [(key: String, value: Int)] = mergedCounts.sorted { lhs, rhs in
      if lhs.value != rhs.value { return lhs.value > rhs.value }
      return lhs.key < rhs.key
    }
    var result: [String] = []
    for entry in sorted {
      result.append(entry.key)
      if result.count >= limit { break }
    }
    return result
  }

  // MARK: - 学习

  public func recordWord(_ word: String) {
    guard let normalized: String = Self.normalizedWord(word) else { return }
    wordCounts[normalized, default: 0] += 1
    pruneWordsIfNeeded()
    dirty = true
    saveIfNeeded()
  }

  public func recordPair(previous: String, next: String) {
    guard let head: String = Self.normalizedWord(previous),
          let tail: String = Self.normalizedWord(next)
    else { return }
    var counts: [String: Int] = pairCounts[head] ?? [:]
    counts[tail, default: 0] += 1
    pairCounts[head] = counts
    prunePairsIfNeeded()
    dirty = true
    saveIfNeeded()
  }

  // MARK: - 上限与淘汰

  private func pruneWordsIfNeeded() {
    guard wordCounts.count > maxWords else { return }
    let sorted: [(key: String, value: Int)] = wordCounts.sorted { lhs, rhs in
      if lhs.value != rhs.value { return lhs.value < rhs.value }
      return lhs.key > rhs.key
    }
    let excess: Int = wordCounts.count - maxWords
    for entry in sorted.prefix(excess) {
      wordCounts.removeValue(forKey: entry.key)
    }
  }

  private func prunePairsIfNeeded() {
    let headKeys: [String] = Array(pairCounts.keys)
    for head in headKeys {
      guard let counts: [String: Int] = pairCounts[head],
            counts.count > maxNextPerHead
      else { continue }
      let sorted: [(key: String, value: Int)] = counts.sorted { lhs, rhs in
        if lhs.value != rhs.value { return lhs.value > rhs.value }
        return lhs.key < rhs.key
      }
      let kept = sorted.prefix(maxNextPerHead)
      var trimmed: [String: Int] = [:]
      for entry in kept {
        trimmed[entry.key] = entry.value
      }
      pairCounts[head] = trimmed
    }
    guard pairCounts.count > maxPairHeads else { return }
    let totals: [(key: String, total: Int)] = pairCounts.map { entry -> (key: String, total: Int) in
      let total: Int = entry.value.values.reduce(0, +)
      return (entry.key, total)
    }.sorted { lhs, rhs in
      if lhs.total != rhs.total { return lhs.total < rhs.total }
      return lhs.key > rhs.key
    }
    let excess: Int = pairCounts.count - maxPairHeads
    for entry in totals.prefix(excess) {
      pairCounts.removeValue(forKey: entry.key)
    }
  }

  // MARK: - 持久化

  private func load() {
    guard let url: URL = storeURL,
          let data: Data = try? Data(contentsOf: url),
          let payload: Payload = try? JSONDecoder().decode(Payload.self, from: data)
    else { return }

    var loadedWords: [String: Int] = [:]
    for entry in payload.words {
      if let normalized: String = Self.normalizedWord(entry.key), entry.value > 0 {
        loadedWords[normalized] = entry.value
      }
    }
    var loadedPairs: [String: [String: Int]] = [:]
    for headEntry in payload.pairs {
      guard let normalizedHead: String = Self.normalizedWord(headEntry.key) else { continue }
      var cleaned: [String: Int] = [:]
      for nextEntry in headEntry.value {
        if let normalizedNext: String = Self.normalizedWord(nextEntry.key), nextEntry.value > 0 {
          cleaned[normalizedNext] = nextEntry.value
        }
      }
      if !cleaned.isEmpty {
        loadedPairs[normalizedHead] = cleaned
      }
    }
    wordCounts = loadedWords
    pairCounts = loadedPairs
    pruneWordsIfNeeded()
    prunePairsIfNeeded()
  }

  /// 落盘（小文件，原子写）。失败静默：学习是增强功能，不打扰输入。
  public func saveIfNeeded() {
    guard dirty, let url: URL = storeURL else { return }
    let payload: Payload = Payload(words: wordCounts, pairs: pairCounts)
    guard let data: Data = try? JSONEncoder().encode(payload) else { return }
    do {
      try data.write(to: url, options: [.atomic])
      dirty = false
    } catch {
      // 写入失败保留 dirty，下次记录再试。
    }
  }
}
