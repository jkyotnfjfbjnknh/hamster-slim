//
//  ClipboardHistoryStore.swift
//  HamsterKeyboardKit
//
//  3.2.66/b96: 剪贴板历史存储。
//  口径：
//  - 仅保留键盘打开时检测到的复制内容，最多 50 条、单条最多 10000 字符。
//  - 纯空白不记录；完全相同的文本再次出现时更新活动时间并置顶，id 不变。
//  - 排序：lastActivityAt 降序、同值 sequence 降序。
//  - App Group JSON 持久化；storeURL 为 nil 时纯内存（单测用）。
//  - 绝不把内容写入 UserDefaults，也不打印内容日志。
//

import Foundation
import HamsterKit

public struct ClipboardHistoryItem: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public var text: String
  /// 毫秒时间戳。
  public var lastActivityAt: Int64
  public var sequence: Int64

  public init(
    id: UUID = UUID(),
    text: String,
    lastActivityAt: Int64,
    sequence: Int64
  ) {
    self.id = id
    self.text = text
    self.lastActivityAt = lastActivityAt
    self.sequence = sequence
  }
}

public final class ClipboardHistoryStore {
  /// 最多保留的剪贴板历史条数。
  public static let maxItems = 50

  /// 单条文本最大字符数（String.count，按字素簇计数）。
  public static let maxCharacters = 10000

  private struct Payload: Codable {
    var version: Int
    var nextSequence: Int64
    var items: [ClipboardHistoryItem]
  }

  public private(set) var items: [ClipboardHistoryItem] = []

  private var nextSequence: Int64 = 0
  private let storeURL: URL?

  /// storeURL 为 nil 时纯内存（测试用）。
  public init(storeURL: URL?) {
    self.storeURL = storeURL
    reload()
  }

  /// App Group 根目录 clipboard_history.json；取不到 App Group 时只内存。
  public convenience init() {
    let url = AppGroupResolver.resolvedGroupURL?.appendingPathComponent("clipboard_history.json")
    self.init(storeURL: url)
  }

  // MARK: - 写入

  /// 记录一段文本。纯空白或超过 maxCharacters 返回 false 且不记录；
  /// 保留原文前后空白。已存在完全相等文本时更新活动时间/sequence 并置顶。
  @discardableResult
  public func upsert(_ text: String, now: Date = Date()) -> Bool {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return false
    }
    guard text.count <= Self.maxCharacters else {
      return false
    }

    nextSequence += 1
    let sequence = nextSequence
    let millis = Int64((now.timeIntervalSince1970 * 1000).rounded())

    if let index = items.firstIndex(where: { $0.text == text }) {
      var item = items.remove(at: index)
      item.lastActivityAt = millis
      item.sequence = sequence
      items.append(item)
    } else {
      items.append(
        ClipboardHistoryItem(
          text: text,
          lastActivityAt: millis,
          sequence: sequence
        )
      )
    }

    sortAndTrim()
    save()
    return true
  }

  /// 点选上屏后置顶。口径与 upsert 一致。
  public func promote(_ text: String, now: Date = Date()) {
    upsert(text, now: now)
  }

  // MARK: - 删除

  /// 删除指定项并落盘，返回被删项。删空后删除存储文件本身，不留空文件。
  @discardableResult
  public func delete(id: UUID) -> ClipboardHistoryItem? {
    guard let index = items.firstIndex(where: { $0.id == id }) else {
      return nil
    }

    let removed = items.remove(at: index)
    if items.isEmpty {
      deleteStoreFile()
    } else {
      save()
    }
    return removed
  }

  // MARK: - 读取

  /// 重新从存储文件读取；文件不存在、损坏或解析失败时当空列表处理。
  public func reload() {
    items = []
    nextSequence = 0

    guard let url = storeURL,
          let data = try? Data(contentsOf: url),
          let payload = try? JSONDecoder().decode(Payload.self, from: data),
          payload.version == 1
    else {
      return
    }

    let loaded = payload.items.filter { item in
      !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && item.text.count <= Self.maxCharacters
    }

    items = loaded
    sortAndTrim()

    let maxItemSequence = items.map(\.sequence).max() ?? 0
    nextSequence = max(0, max(payload.nextSequence, maxItemSequence))
  }

  // MARK: - 排序与淘汰

  private func sortAndTrim() {
    items.sort { lhs, rhs in
      if lhs.lastActivityAt != rhs.lastActivityAt {
        return lhs.lastActivityAt > rhs.lastActivityAt
      }
      if lhs.sequence != rhs.sequence {
        return lhs.sequence > rhs.sequence
      }
      return lhs.id.uuidString < rhs.id.uuidString
    }

    if items.count > Self.maxItems {
      items.removeLast(items.count - Self.maxItems)
    }
  }

  // MARK: - 持久化

  /// 落盘 JSON（小文件，原子写）。失败静默，不打扰输入，也不打印内容。
  private func save() {
    guard let url = storeURL else { return }

    let payload = Payload(
      version: 1,
      nextSequence: nextSequence,
      items: items
    )
    guard let data = try? JSONEncoder().encode(payload) else { return }

    let directory = url.deletingLastPathComponent()
    if !FileManager.default.fileExists(atPath: directory.path) {
      _ = try? FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true
      )
    }

    do {
      try data.write(to: url, options: [.atomic])
    } catch {
      return
    }

    // 每次写后重新设置：不参与 iCloud/iTunes 备份，并采用文件保护。
    var resourceValues = URLResourceValues()
    resourceValues.isExcludedFromBackup = true
    var fileURL = url
    _ = try? fileURL.setResourceValues(resourceValues)

    _ = try? FileManager.default.setAttributes(
      [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
      ofItemAtPath: url.path
    )
  }

  private func deleteStoreFile() {
    guard let url = storeURL else { return }
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    _ = try? FileManager.default.removeItem(at: url)
  }
}
