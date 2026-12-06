//
//  FileManager+UserDataPersistence.swift
//
//  3.2.7：覆盖安装 / 重签后个人数据不丢。
//
//  个人数据分三处，任何一处的「容器身份」变了，那部分就像被清空了：
//  · 键盘学到的词（rime_ice.userdb 等 LevelDB 目录）：键盘扩展自己的沙盒（键盘始终不用组目录跑引擎）。
//    键盘扩展的 bundle id 变了 → 新沙盒、词全没。
//  · 设置（UserDefaults.hamster）、常用语（custom_phrases.json）、部署产物：App Group。
//    重签时描述文件里的组变了 → AppGroupResolver 选到新组 → 设置、常用语全没、键盘也没有 build。
//  · 主 App 自己的沙盒：只有主 App 的 bundle id 变了才会丢。
//
//  这里做三件事（都只「补缺」，从不覆盖已有数据）：
//  1. 键盘有完全访问时，把自己沙盒里的 *.userdb 备份到组里 UserDictBackup/（键盘隐藏时、有变化才拷）。
//  2. 键盘沙盒里一个 userdb 都没有（新沙盒）时，从组里 UserDictBackup/ 拷回来。
//  3. 主 App 每次启动/进后台把组里的设置、常用语、词库备份镜像到主 App 沙盒
//     （Library/Application Support/HamsterPersist）；启动时组里缺什么，先从描述文件里的其他组找，
//     再从镜像补回来。
//

import Foundation
import OSLog

public extension FileManager {
  /// 组里的用户词库备份目录（键盘写、主 App 与键盘读）。
  static var appGroupUserDictBackupDirectory: URL {
    shareURL.appendingPathComponent("UserDictBackup", isDirectory: true)
  }

  /// 主 App 沙盒里的个人数据镜像（不在「文件」App 里显示）。
  static var persistentMirrorDirectory: URL {
    let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
    return base.appendingPathComponent("HamsterPersist", isDirectory: true)
  }

  /// 目录下（含 sync/ 子目录）的 RIME 用户词库条目：*.userdb 目录、*.userdb.txt 快照。
  static func rimeUserDictionaryItems(in directory: URL) -> [URL] {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: nil) else { return [] }
    var items: [URL] = []
    for case let url as URL in enumerator {
      let name = url.lastPathComponent
      if name == "build" || name == "UserDictBackup" { enumerator.skipDescendants(); continue }
      if name.hasSuffix(".userdb") || name.hasSuffix(".userdb.txt") || name.hasSuffix(".userdb.kct") {
        items.append(url)
        enumerator.skipDescendants()
      }
    }
    return items
  }

  /// 词库内容签名（文件相对路径 + 大小 + 修改时间），用来判断要不要重新备份。
  private static func userDictionarySignature(_ items: [URL], root: URL) -> String {
    let fm = FileManager.default
    var parts: [String] = []
    for item in items {
      var files = [item]
      if let e = fm.enumerator(at: item, includingPropertiesForKeys: nil) {
        files += e.compactMap { $0 as? URL }
      }
      for file in files {
        guard let attrs = try? fm.attributesOfItem(atPath: file.path) else { continue }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        parts.append("\(file.path.replacingOccurrences(of: root.path, with: "")):\(size):\(Int(mtime))")
      }
    }
    return parts.sorted().joined(separator: "|")
  }

  // MARK: - 键盘侧

  private static let keyboardBackupSignatureKey = "hamster.keyboard.userDictBackupSignature"
  private static let keyboardRestoreCheckedKey = "hamster.keyboard.userDictRestoreChecked.v1"

  /// 键盘：把沙盒里的用户词库拷到组里 UserDictBackup/（需要完全访问；没有时写不进组，静默跳过）。
  /// 先拷到临时目录再整体替换，拷一半失败不会坏掉旧备份。返回是否真的备份了。
  @discardableResult
  static func backupKeyboardUserDictionariesToAppGroup() -> Bool {
    let fm = FileManager.default
    let src = sandboxUserDataDirectory
    let dst = appGroupUserDictBackupDirectory
    guard AppGroupResolver.isAvailable, src.standardizedFileURL != appGroupUserDataDirectoryURL.standardizedFileURL else { return false }
    let items = rimeUserDictionaryItems(in: src)
    guard !items.isEmpty else { return false }
    let signature = userDictionarySignature(items, root: src)
    if UserDefaults.standard.string(forKey: keyboardBackupSignatureKey) == signature, fm.fileExists(atPath: dst.path) { return false }
    let temp = shareURL.appendingPathComponent("UserDictBackup.tmp", isDirectory: true)
    do {
      try? fm.removeItem(at: temp)
      try fm.createDirectory(at: temp, withIntermediateDirectories: true)
      for item in items {
        let relative = item.path.replacingOccurrences(of: src.path, with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let target = temp.appendingPathComponent(relative)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let e = fm.enumerator(at: item, includingPropertiesForKeys: nil), (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
          // LevelDB 目录：LOCK 文件不拷（恢复时由 LevelDB 自己建）。
          try fm.createDirectory(at: target, withIntermediateDirectories: true)
          for case let file as URL in e where file.lastPathComponent != "LOCK" {
            let fileTarget = target.appendingPathComponent(file.path.replacingOccurrences(of: item.path, with: ""))
            if (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
              try fm.createDirectory(at: fileTarget, withIntermediateDirectories: true)
            } else {
              try fm.copyItem(at: file, to: fileTarget)
            }
          }
        } else {
          try fm.copyItem(at: item, to: target)
        }
      }
      let marker = "backup-time=\(Int(Date().timeIntervalSince1970))\nsource=keyboard\n"
      try marker.write(to: temp.appendingPathComponent("BACKUP-INFO.txt"), atomically: true, encoding: .utf8)
      if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
      try fm.moveItem(at: temp, to: dst)
      UserDefaults.standard.set(signature, forKey: keyboardBackupSignatureKey)
      Logger.statistics.notice("userdb backup to app group: \(items.count) items")
      return true
    } catch {
      try? fm.removeItem(at: temp)
      Logger.statistics.notice("userdb backup skipped (no full access?): \(error.localizedDescription)")
      return false
    }
  }

  /// 键盘：本沙盒第一次检查时（新装或键盘扩展换了沙盒），若没有任何用户词库而组里有备份，拷回来。
  /// 只做一次（记在键盘本机 UserDefaults）；须在 RIME 引擎启动前调用。返回恢复的条目数。
  @discardableResult
  static func restoreKeyboardUserDictionariesIfNeeded() -> Int {
    let fm = FileManager.default
    #if DEBUG
    // CI 模拟「键盘扩展换了新沙盒」：放一个标记文件就把恢复标记清掉。
    let debugMarker = sandboxUserDataDirectory.appendingPathComponent(".debug-reset-restore")
    if fm.fileExists(atPath: debugMarker.path) {
      try? fm.removeItem(at: debugMarker)
      UserDefaults.standard.removeObject(forKey: keyboardRestoreCheckedKey)
    }
    #endif
    guard !UserDefaults.standard.bool(forKey: keyboardRestoreCheckedKey) else { return 0 }
    guard AppGroupResolver.isAvailable else {
      Logger.statistics.notice("userdb restore skipped: app group unavailable")
      return 0
    }
    let dst = sandboxUserDataDirectory
    let src = appGroupUserDictBackupDirectory
    guard src.standardizedFileURL != dst.standardizedFileURL else { return 0 }
    // 本沙盒已有词库：说明不是新沙盒，以后也不再恢复（防止「清空个人词库」后又被拷回来）。
    let existing = rimeUserDictionaryItems(in: dst)
    if !existing.isEmpty {
      UserDefaults.standard.set(true, forKey: keyboardRestoreCheckedKey)
      Logger.statistics.notice("userdb restore not needed: sandbox already has \(existing.count) items")
      return 0
    }
    guard fm.fileExists(atPath: src.path) else {
      UserDefaults.standard.set(true, forKey: keyboardRestoreCheckedKey)
      Logger.statistics.notice("userdb restore: no app group backup")
      return 0
    }
    var restored = 0
    do {
      try fm.createDirectory(at: dst, withIntermediateDirectories: true)
      for item in rimeUserDictionaryItems(in: src) {
        let relative = item.path.replacingOccurrences(of: src.path, with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let target = dst.appendingPathComponent(relative)
        guard !fm.fileExists(atPath: target.path) else { continue }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: item, to: target)
        restored += 1
      }
      UserDefaults.standard.set(true, forKey: keyboardRestoreCheckedKey)
      Logger.statistics.notice("userdb restored from app group backup: \(restored) items")
    } catch {
      Logger.statistics.error("userdb restore error: \(error.localizedDescription)")
    }
    return restored
  }

  // MARK: - 主 App 侧

  private static let mirrorDefaultsFile = "group-defaults.plist"
  private static let mirrorGroupNameFile = "group-name.txt"

  /// 组 UserDefaults 里不跟个人数据走的键（每台设备/每次运行自己算的东西）。
  private static func isVolatileDefaultsKey(_ key: String) -> Bool {
    key.hasPrefix("NS") || key.hasPrefix("Apple") || key.hasPrefix("com.apple") || key.hasPrefix("AK") || key.hasPrefix("PK")
  }

  /// 组 UserDefaults 的持久域（只含该组自己的键）；读不到时退回 suite 的 dictionaryRepresentation（会混进全局键，靠过滤去掉）。
  private static func groupDefaultsDomain(_ name: String) -> [String: Any]? {
    if let domain = UserDefaults.standard.persistentDomain(forName: name), !domain.isEmpty { return domain }
    guard let suite = UserDefaults(suiteName: name) else { return nil }
    let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
    let dict = suite.dictionaryRepresentation().filter { global[$0.key] == nil && !isVolatileDefaultsKey($0.key) }
    return dict.isEmpty ? nil : dict
  }

  /// 主 App：把组里的个人数据（设置、常用语、词库备份）镜像到主 App 沙盒。
  /// 组里没有的东西不删镜像（只增不减，除非用户「清空个人词库」）。
  static func mirrorPersonalDataToSandbox() {
    let fm = FileManager.default
    let mirror = persistentMirrorDirectory
    do {
      try fm.createDirectory(at: mirror, withIntermediateDirectories: true)
      let phrases = customPhrasesJSONURL
      if fm.fileExists(atPath: phrases.path) {
        let dst = mirror.appendingPathComponent("custom_phrases.json")
        try? fm.removeItem(at: dst)
        try fm.copyItem(at: phrases, to: dst)
      }
      let backup = appGroupUserDictBackupDirectory
      if fm.fileExists(atPath: backup.path), !rimeUserDictionaryItems(in: backup).isEmpty {
        let dst = mirror.appendingPathComponent("UserDictBackup", isDirectory: true)
        try? fm.removeItem(at: dst)
        try fm.copyItem(at: backup, to: dst)
      }
      if let name = AppGroupResolver.resolvedGroupName, let domain = groupDefaultsDomain(name) {
        let filtered = domain.filter { !isVolatileDefaultsKey($0.key) }
        if !filtered.isEmpty {
          let data = try PropertyListSerialization.data(fromPropertyList: filtered, format: .binary, options: 0)
          try data.write(to: mirror.appendingPathComponent(mirrorDefaultsFile), options: .atomic)
        }
        try name.write(to: mirror.appendingPathComponent(mirrorGroupNameFile), atomically: true, encoding: .utf8)
      }
    } catch {
      Logger.statistics.error("mirror personal data error: \(error.localizedDescription)")
    }
  }

  /// 主 App：「清空个人词库」时把组里和镜像里的词库备份一起删掉，免得以后又被恢复。
  static func removeUserDictionaryBackups() {
    let fm = FileManager.default
    try? fm.removeItem(at: appGroupUserDictBackupDirectory)
    try? fm.removeItem(at: persistentMirrorDirectory.appendingPathComponent("UserDictBackup", isDirectory: true))
  }

  /// 主 App 启动最早调用（读配置之前）：当前组缺个人数据时，从描述文件里的其他组、再从沙盒镜像补回来。
  /// 只补缺，不覆盖当前组已有的任何键或文件。返回一段说明（没补任何东西时为 nil）。
  @discardableResult
  static func restorePersonalDataIfNeeded() -> String? {
    let fm = FileManager.default
    var notes: [String] = []
    let currentName = AppGroupResolver.resolvedGroupName
    let mirror = persistentMirrorDirectory
    let previousName = try? String(contentsOf: mirror.appendingPathComponent(mirrorGroupNameFile), encoding: .utf8)
    if let previousName, let currentName, previousName != currentName {
      notes.append("应用组由 \(previousName) 变为 \(currentName)")
    }

    // 候选来源：其他可访问的组（旧组还在描述文件里时）+ 沙盒镜像。
    var otherGroupRoots: [(name: String, root: URL)] = []
    for name in AppGroupResolver.candidateGroups where name != currentName {
      if let url = fm.containerURL(forSecurityApplicationGroupIdentifier: name) {
        otherGroupRoots.append((name, url))
      }
    }

    // 1. 常用语
    let phrases = customPhrasesJSONURL
    if !fm.fileExists(atPath: phrases.path) {
      let sources = otherGroupRoots.map { $0.root.appendingPathComponent("InputSchema/custom_phrases.json") } + [mirror.appendingPathComponent("custom_phrases.json")]
      if let src = sources.first(where: { fm.fileExists(atPath: $0.path) }) {
        try? fm.createDirectory(at: phrases.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.copyItem(at: src, to: phrases)) != nil { notes.append("常用语已恢复") }
      }
    }

    // 2. 词库备份（键盘新沙盒会从这里恢复）
    let backup = appGroupUserDictBackupDirectory
    if rimeUserDictionaryItems(in: backup).isEmpty {
      let sources = otherGroupRoots.map { $0.root.appendingPathComponent("InputSchema/UserDictBackup", isDirectory: true) } + [mirror.appendingPathComponent("UserDictBackup", isDirectory: true)]
      if let src = sources.first(where: { !rimeUserDictionaryItems(in: $0).isEmpty }) {
        try? fm.removeItem(at: backup)
        try? fm.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.copyItem(at: src, to: backup)) != nil { notes.append("词库备份已恢复") }
      }
    }

    // 3. 设置（组 UserDefaults）：只补当前组没有的键
    if let currentName, let shared = UserDefaults(suiteName: currentName) {
      var candidates: [[String: Any]] = []
      for (name, _) in otherGroupRoots {
        if let domain = groupDefaultsDomain(name), !domain.isEmpty { candidates.append(domain) }
      }
      if let data = try? Data(contentsOf: mirror.appendingPathComponent(mirrorDefaultsFile)),
         let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
        candidates.append(dict)
      }
      var added = 0
      for domain in candidates {
        for (key, value) in domain where !isVolatileDefaultsKey(key) && shared.object(forKey: key) == nil {
          shared.set(value, forKey: key)
          added += 1
        }
        if added > 0 { break }
      }
      if added > 0 { notes.append("设置已恢复（\(added) 项）") }
    }

    guard !notes.isEmpty else { return nil }
    let text = notes.joined(separator: "；")
    Logger.statistics.info("restore personal data: \(text)")
    return text
  }

  /// 组里有没有主 App 部署好的 RIME 产物（换组后没有，需要重新部署）。
  static var appGroupHasDeployedBuild: Bool {
    let build = appGroupUserDataDirectoryURL.appendingPathComponent("build", isDirectory: true)
    return ((try? FileManager.default.contentsOfDirectory(atPath: build.path)) ?? []).contains { $0.hasSuffix(".bin") }
  }
}
