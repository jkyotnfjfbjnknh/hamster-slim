//
//  NextWordFileTable.swift
//  语料统计下文表（3.2.21）：nextword.tsv 随全量词库包下发，落在 Rime
//  的 build 目录里（词库包安装只搬 build/，故表必须放这儿）。键盘扩展
//  只读本地文件、零联网；主 App 更新词库包后 mtime 变化即自动重载。
//
//  3.2.41: 候选路径按顺序取第一个「存在且可读」的表：调用方先给
//  nextword_pi.tsv（新版），再给 nextword.tsv（旧版备用）。新版缺失、
//  读不出或解析为空时自动回退旧表；旧包只有 nextword.tsv 也照常工作。
//
//  格式：每行 `词头\t下文1,下文2,...`，词头已排序。全表约 5 万词头、
//  1.3MB，整表载入建字典（解析毫秒级），查询零 IO。
//

import Foundation

public final class NextWordFileTable {
  private let candidateURLs: [URL]
  private var table: [String: [String]] = [:]
  private var loadedURL: URL?
  private var loadedMtime: Date?
  private var loadAttempted = false

  public init(candidateURLs: [URL]) {
    self.candidateURLs = candidateURLs
  }

  /// 首次查询时载入；此后文件被词库包更新替换（mtime 变）时重载。
  /// 按候选顺序挑第一个存在且可读、解析出非空表的文件；读不到则回退下一个。
  public func reloadIfNeeded() {
    for url in candidateURLs {
      guard FileManager.default.fileExists(atPath: url.path) else { continue }
      let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
      if loadAttempted, url == loadedURL, mtime == loadedMtime {
        return
      }
      guard let data = try? Data(contentsOf: url),
            let text = String(data: data, encoding: .utf8)
      else {
        continue
      }
      var parsed: [String: [String]] = [:]
      parsed.reserveCapacity(50_000)
      for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
        guard let tab = line.firstIndex(of: "\t") else { continue }
        let head = String(line[line.startIndex ..< tab])
        let rest = line[line.index(after: tab)...]
        if !head.isEmpty, !rest.isEmpty {
          parsed[head] = rest.split(separator: ",").map(String.init)
        }
      }
      guard !parsed.isEmpty else { continue }
      table = parsed
      loadedURL = url
      loadedMtime = mtime
      loadAttempted = true
      return
    }
    // 没有任何可读候选：保持空表（预测器自动退回种子表/学习表）。
    table = [:]
    loadedURL = nil
    loadedMtime = nil
    loadAttempted = true
  }

  public func nextWords(after head: String) -> [String]? {
    table[head]
  }

  public func contains(_ head: String) -> Bool {
    table[head] != nil
  }

  public var headCount: Int {
    table.count
  }
}
