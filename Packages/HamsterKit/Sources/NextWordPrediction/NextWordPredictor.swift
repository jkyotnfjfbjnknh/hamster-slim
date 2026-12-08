//
//  NextWordPredictor.swift
//  九键下文预测（3.2.19）：上屏一个词后，按「静态搭配种子表 + 本地学习」
//  给出下一词候选。纯本地：学习记录只存 App Group 的一个 JSON 文件，
//  不联网、不出设备（与隐私审计口径一致）。
//
//  排序：学到的搭配优先（按次数降序），其次种子表原序；去重后截断。
//  查表键：整词优先，未命中时退到尾 2 字、尾 1 字（整句上屏时用尾词接续）。
//

import Foundation

public final class NextWordPredictor {
  /// 学习记录：词头 -> (下一词 -> 次数)
  private var learned: [String: [String: Int]] = [:]
  private let storeURL: URL?
  private var dirty = false

  /// 语料统计表（3.2.21，随词库包下发）。查表序：学习 → 统计表 → 种子表兜底。
  public var fileTable: NextWordFileTable?

  private static let maxHeads = 400
  private static let maxNextPerHead = 12

  /// storeURL 为 nil 时纯内存（测试用）。
  public init(storeURL: URL?) {
    self.storeURL = storeURL
    if let url = storeURL,
       let data = try? Data(contentsOf: url),
       let decoded = try? JSONDecoder().decode([String: [String: Int]].self, from: data)
    {
      self.learned = decoded
    }
  }

  // MARK: - 查询

  /// 给出 `word` 之后的下文预测（最多 limit 个）。非中文或无搭配时返回空。
  public func predictions(after word: String, limit: Int = 9) -> [String] {
    guard Self.isPredictable(word) else { return [] }
    fileTable?.reloadIfNeeded()
    guard let head = lookupHead(for: word) else { return [] }

    var result: [String] = []
    // 1) 学习搭配：次数降序，同次按种子序稳定
    if let counts = learned[head] {
      let seedOrder = NextWordSeeds.table[head] ?? []
      let sorted = counts.sorted { a, b in
        if a.value != b.value { return a.value > b.value }
        let ia = seedOrder.firstIndex(of: a.key) ?? Int.max
        let ib = seedOrder.firstIndex(of: b.key) ?? Int.max
        return ia < ib
      }
      for (next, _) in sorted where !result.contains(next) {
        result.append(next)
      }
    }
    // 2) 语料统计表：真词频序补齐（3.2.21）
    for next in fileTable?.nextWords(after: head) ?? [] where !result.contains(next) {
      result.append(next)
    }
    // 3) 种子搭配：原序兜底（统计表未覆盖的词头与搭配缺口）
    for next in NextWordSeeds.table[head] ?? [] where !result.contains(next) {
      result.append(next)
    }
    return Array(result.prefix(limit))
  }

  /// 词头解析：整词 -> 尾 2 字 -> 尾 1 字，取第一个在种子表或学习表里有的。
  private func lookupHead(for word: String) -> String? {
    var candidates = [word]
    if word.count > 2 { candidates.append(String(word.suffix(2))) }
    if word.count > 1 { candidates.append(String(word.suffix(1))) }
    for c in candidates {
      if NextWordSeeds.table[c] != nil || learned[c] != nil || (fileTable?.contains(c) ?? false) {
        return c
      }
    }
    return nil
  }

  // MARK: - 学习

  /// 记录一次真实发生的搭配（上屏 prev 之后上屏了 next）。
  public func record(previous: String, next: String) {
    guard Self.isPredictable(previous), Self.isPredictable(next), previous != next else { return }
    // 学习键用与查表一致的词头解析，保证学到的能被查到
    let head = lookupHead(for: previous) ?? previous
    var counts = learned[head] ?? [:]
    counts[next, default: 0] += 1
    // 每词头只留次数最高的若干个
    if counts.count > Self.maxNextPerHead {
      let kept = counts.sorted { $0.value > $1.value }.prefix(Self.maxNextPerHead)
      counts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
    learned[head] = counts
    // 词头总量封顶：删总次数最低的词头
    if learned.count > Self.maxHeads {
      let totals = learned.map { ($0.key, $0.value.values.reduce(0, +)) }.sorted { $0.1 < $1.1 }
      for (key, _) in totals.prefix(learned.count - Self.maxHeads) {
        learned.removeValue(forKey: key)
      }
    }
    dirty = true
    saveIfNeeded()
  }

  /// 落盘（小文件，原子写）。失败静默：预测是增强功能，不值得打扰输入。
  public func saveIfNeeded() {
    guard dirty, let url = storeURL else { return }
    dirty = false
    guard let data = try? JSONEncoder().encode(learned) else { return }
    try? data.write(to: url, options: [.atomic])
  }

  // MARK: - 资格

  /// 只对纯中文短词预测：含字母/数字/标点的上屏内容一律不触发。
  public static func isPredictable(_ text: String) -> Bool {
    guard !text.isEmpty, text.count <= 8 else { return false }
    return text.unicodeScalars.allSatisfy { scalar in
      (0x4E00 ... 0x9FFF).contains(scalar.value)
    }
  }

  /// 键盘弹出/光标移动时，从光标前文取尾部连续中文（最多 8 字）作预测
  /// 种子（3.2.22）。标点、空格、字母、数字都会截断；前文为空或尾部
  /// 不是中文时返回 nil（无从预测）。返回的字符串必过 isPredictable。
  public static func documentTailForPrediction(_ context: String?) -> String? {
    guard let context, !context.isEmpty else { return nil }
    var tail: [Character] = []
    for ch in context.reversed() {
      guard ch.unicodeScalars.allSatisfy({ (0x4E00 ... 0x9FFF).contains($0.value) }) else { break }
      tail.append(ch)
      if tail.count == 8 { break }
    }
    guard !tail.isEmpty else { return nil }
    return String(tail.reversed())
  }
}
