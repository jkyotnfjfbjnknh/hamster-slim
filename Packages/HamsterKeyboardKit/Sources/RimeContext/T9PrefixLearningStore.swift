//
//  T9PrefixLearningStore.swift
//  HamsterKeyboardKit
//
//  3.2.54: 九键键位前缀学习。
//  - 记录「完整键位串 -> 上屏词 -> 次数」。
//  - 查询时返回完整键位串以当前前缀开头、严格更长且次数 >= 2 的词。
//  - App Group JSON 持久化；storeURL 为 nil 时纯内存（测试用）。
//

import Foundation

public final class T9PrefixLearningStore {
  /// 最多保留的键位串条数。
  public static let maxKeys: Int = 1000

  /// 每个键位串最多保留的词数。
  public static let maxWordsPerKeys: Int = 8

  private struct Payload: Codable {
    var entries: [String: [String: Int]]
  }

  /// 测试可通过 @testable 读取，用于验证上限淘汰。
  private(set) var entries: [String: [String: Int]] = [:]

  private let storeURL: URL?
  private let maxKeys: Int
  private let maxWordsPerKeys: Int
  private var dirty: Bool = false

  /// storeURL 为 nil 时纯内存（测试用）。
  public init(
    storeURL: URL?,
    maxKeys: Int = T9PrefixLearningStore.maxKeys,
    maxWordsPerKeys: Int = T9PrefixLearningStore.maxWordsPerKeys
  ) {
    self.storeURL = storeURL
    self.maxKeys = maxKeys
    self.maxWordsPerKeys = maxWordsPerKeys
    load()
  }

  // MARK: - 校验

  /// 键位串：全为数字 2-9 且长度 >= 4。
  public static func isValidKeys(_ keys: String) -> Bool {
    guard keys.count >= 4 else { return false }
    return keys.allSatisfy { ch in
      ch >= "2" && ch <= "9"
    }
  }

  /// 汉字：CJK 统一表意文字，长度 2-12。
  public static func isValidWord(_ word: String) -> Bool {
    let scalars = word.unicodeScalars
    guard scalars.count >= 2, scalars.count <= 12 else { return false }
    return scalars.allSatisfy { isCJKUnifiedIdeograph($0) }
  }

  private static func isCJKUnifiedIdeograph(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x4E00...0x9FFF,
         0x3400...0x4DBF,
         0x20000...0x2A6DF,
         0x2A700...0x2B73F,
         0x2B740...0x2B81F,
         0x2B820...0x2CEAF,
         0x2CEB0...0x2EBEF,
         0x30000...0x3134F,
         0x31350...0x323AF:
      return true
    default:
      return false
    }
  }

  // MARK: - 学习

  /// 记录一次「完整键位串 -> 上屏词」。校验不通过直接忽略。
  public func record(keys: String, word: String) {
    guard Self.isValidKeys(keys), Self.isValidWord(word) else { return }

    var words = entries[keys] ?? [:]
    words[word, default: 0] += 1
    entries[keys] = words

    pruneWordsIfNeeded(for: keys)
    pruneKeysIfNeeded()

    dirty = true
    saveIfNeeded()
  }

  // MARK: - 查询

  /// 前缀建议：返回完整键位串严格更长且次数 >= 2 的词。
  /// 排序：次数降序、词长升序、字典序；按词去重。
  public func suggestions(forPrefix prefix: String, limit: Int = 3) -> [(keys: String, word: String)] {
    guard limit > 0 else { return [] }

    var collected: [(keys: String, word: String, count: Int)] = []
    for (keys, words) in entries {
      guard keys.count > prefix.count, keys.hasPrefix(prefix) else { continue }
      for (word, count) in words where count >= 2 {
        collected.append((keys, word, count))
      }
    }

    collected.sort { lhs, rhs in
      if lhs.count != rhs.count { return lhs.count > rhs.count }
      if lhs.word.count != rhs.word.count { return lhs.word.count < rhs.word.count }
      if lhs.word != rhs.word { return lhs.word < rhs.word }
      return lhs.keys < rhs.keys
    }

    var result: [(keys: String, word: String)] = []
    var seenWords = Set<String>()
    for entry in collected {
      guard !seenWords.contains(entry.word) else { continue }
      seenWords.insert(entry.word)
      result.append((entry.keys, entry.word))
      if result.count >= limit { break }
    }
    return result
  }

  // MARK: - 上限与淘汰

  private func pruneWordsIfNeeded(for keys: String) {
    guard var words = entries[keys], words.count > maxWordsPerKeys else { return }

    let sorted = words.sorted { lhs, rhs in
      if lhs.value != rhs.value { return lhs.value < rhs.value }
      return lhs.key > rhs.key
    }
    let excess = words.count - maxWordsPerKeys
    for entry in sorted.prefix(excess) {
      words.removeValue(forKey: entry.key)
    }
    entries[keys] = words
  }

  private func pruneKeysIfNeeded() {
    guard entries.count > maxKeys else { return }

    let sorted = entries.map { entry -> (key: String, total: Int) in
      let total = entry.value.values.reduce(0, +)
      return (entry.key, total)
    }.sorted { lhs, rhs in
      if lhs.total != rhs.total { return lhs.total < rhs.total }
      return lhs.key > rhs.key
    }

    let excess = entries.count - maxKeys
    for entry in sorted.prefix(excess) {
      entries.removeValue(forKey: entry.key)
    }
  }

  // MARK: - 持久化

  private func load() {
    guard let url = storeURL,
          let data = try? Data(contentsOf: url),
          let payload = try? JSONDecoder().decode(Payload.self, from: data)
    else { return }

    var loaded: [String: [String: Int]] = [:]
    for (keys, words) in payload.entries {
      guard Self.isValidKeys(keys) else { continue }
      var cleaned: [String: Int] = [:]
      for (word, count) in words where count > 0 && Self.isValidWord(word) {
        cleaned[word] = count
      }
      if !cleaned.isEmpty {
        loaded[keys] = cleaned
      }
    }

    entries = loaded
    for keys in Array(entries.keys) {
      pruneWordsIfNeeded(for: keys)
    }
    pruneKeysIfNeeded()
  }

  /// 落盘（小文件，原子写）。失败静默：学习是增强功能，不打扰输入。
  public func saveIfNeeded() {
    guard dirty, let url = storeURL else { return }
    let payload = Payload(entries: entries)
    guard let data = try? JSONEncoder().encode(payload) else { return }
    do {
      try data.write(to: url, options: [.atomic])
      dirty = false
    } catch {
      // 写入失败保留 dirty，下次记录再试。
    }
  }
}
