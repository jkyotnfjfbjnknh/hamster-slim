//
//  FileManager+DictUpdate.swift
//  HamsterKit
//
//  下载词库包的落盘与应用（3.2.15）：
//  - 词库包存放在共享目录的 DictUpdate/pack（与 InputSchema 并列，
//    不进 SharedSupport/Rime 两棵会被部署整树覆盖同步的目录）；
//  - 安装 = 旧包挪 backup → 新包就位 → overlay 到组 SharedSupport/build
//    与组 Rime/build；部署失败可 rollbackDictPack 回旧包，成功后
//    confirmDictPackInstall 清 backup；
//  - deployment()/restRime() 每次都会用安装包内置数据重刷组目录，
//    末尾统一调 applyInstalledDictPackOverlay 把下载词库盖回去，
//    保证「重新部署」不把已更新词库冲回内置版。
//  本文件只有文件 IO，无网络代码。
//

import Foundation
import OSLog

public extension FileManager {
  // MARK: - 路径

  /// 词库更新在共享目录下的根（组可用时在组容器内，组不可用时退回沙盒）
  static var dictUpdateDirectoryURL: URL {
    shareURL.appendingPathComponent("DictUpdate", isDirectory: true)
  }

  /// 当前生效的词库包目录（内含 build/ 与 pack-info.json）
  static var dictUpdatePackDirectoryURL: URL {
    dictUpdateDirectoryURL.appendingPathComponent("pack", isDirectory: true)
  }

  /// 上一个词库包的备份（安装后、部署确认前保留，失败回滚用）
  static var dictUpdatePackBackupDirectoryURL: URL {
    dictUpdateDirectoryURL.appendingPathComponent("pack.backup", isDirectory: true)
  }

  /// 当前词库包的 build 目录
  static var dictUpdatePackBuildDirectoryURL: URL {
    dictUpdatePackDirectoryURL.appendingPathComponent("build", isDirectory: true)
  }

  // MARK: - 包布局校验

  /// 词库包 build/ 的核心产物名单（与 CI 出包校验、部署产物同一份）
  static let dictPackCoreArtifacts = [
    "default.yaml", "rime_ice.schema.yaml", "t9.schema.yaml",
    "rime_ice.table.bin", "rime_ice.prism.bin",
  ]

  /// build 目录是否含齐核心产物且都非空
  static func dictPackBuildIsValid(_ buildDir: URL) -> Bool {
    dictPackCoreArtifacts.allSatisfy { name in
      let path = buildDir.appendingPathComponent(name).path
      guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber else {
        return false
      }
      return size.intValue > 0
    }
  }

  /// 当前已安装词库包是否完好
  static var installedDictPackIsValid: Bool {
    dictPackBuildIsValid(dictUpdatePackBuildDirectoryURL)
  }

  /// 当前词库包 pack-info.json 里记录的版本与哈希（安装时写入）
  static var dictUpdatePackInfo: (version: String, sha256: String)? {
    let url = dictUpdatePackDirectoryURL.appendingPathComponent("pack-info.json")
    guard let data = try? Data(contentsOf: url),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let version = object["version"] as? String,
          let sha256 = object["sha256"] as? String
    else { return nil }
    return (version, sha256)
  }

  // MARK: - 安装 / 回滚 / 确认

  /// 安装已校验的词库包 staging 目录（根下含 build/）：
  /// 旧包挪到 backup，新包只取 build/ 就位并写 pack-info.json，随后 overlay。
  /// 任一步失败都尽量把旧包挪回原位再抛错，不留半成品。
  static func installDictPack(stagingDir: URL, version: String, sha256: String) throws {
    let fm = FileManager.default
    let stagingBuild = stagingDir.appendingPathComponent("build", isDirectory: true)
    guard dictPackBuildIsValid(stagingBuild) else {
      throw DictUpdateError.packInvalid("缺少核心产物（build/rime_ice.table.bin 等）")
    }
    try fm.createDirectory(at: dictUpdateDirectoryURL, withIntermediateDirectories: true)
    if fm.fileExists(atPath: dictUpdatePackBackupDirectoryURL.path) {
      try fm.removeItem(at: dictUpdatePackBackupDirectoryURL)
    }
    var movedOldAside = false
    if fm.fileExists(atPath: dictUpdatePackDirectoryURL.path) {
      try fm.moveItem(at: dictUpdatePackDirectoryURL, to: dictUpdatePackBackupDirectoryURL)
      movedOldAside = true
    }
    do {
      try fm.createDirectory(at: dictUpdatePackDirectoryURL, withIntermediateDirectories: true)
      try fm.copyItem(at: stagingBuild, to: dictUpdatePackBuildDirectoryURL)
      let info: [String: Any] = [
        "version": version,
        "sha256": sha256,
        "installedAt": ISO8601DateFormatter().string(from: Date()),
      ]
      let infoData = try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])
      try infoData.write(to: dictUpdatePackDirectoryURL.appendingPathComponent("pack-info.json"))
    } catch {
      try? fm.removeItem(at: dictUpdatePackDirectoryURL)
      if movedOldAside {
        try? fm.moveItem(at: dictUpdatePackBackupDirectoryURL, to: dictUpdatePackDirectoryURL)
      }
      throw DictUpdateError.installFailed(error.localizedDescription)
    }
    applyInstalledDictPackOverlay()
  }

  /// 回滚到安装前的词库包（部署失败时调用）；没有 backup 时静默返回。
  static func rollbackDictPack() {
    let fm = FileManager.default
    guard fm.fileExists(atPath: dictUpdatePackBackupDirectoryURL.path) else { return }
    try? fm.removeItem(at: dictUpdatePackDirectoryURL)
    try? fm.moveItem(at: dictUpdatePackBackupDirectoryURL, to: dictUpdatePackDirectoryURL)
    applyInstalledDictPackOverlay()
    Logger.statistics.info("dict pack rolled back to previous pack")
  }

  /// 安装确认（部署成功后调用）：清掉 backup。
  static func confirmDictPackInstall() {
    try? FileManager.default.removeItem(at: dictUpdatePackBackupDirectoryURL)
  }

  // MARK: - Overlay

  /// 把已安装词库包的 build 产物覆盖到组 SharedSupport/build 与组 Rime/build
  /// （同名文件替换；跳过 hamster.plist——那是部署按配置生成的文件，
  /// 词库包不得覆盖）。无包或包不完好时静默跳过；单处失败只记日志，
  /// 绝不让部署流程因此失败。键盘组模式实际读的就是组 Rime/build，
  /// 文件大小与时间戳变化会触发键盘侧签名变化检测并重同步。
  static func applyInstalledDictPackOverlay() {
    let fm = FileManager.default
    let srcBuild = dictUpdatePackBuildDirectoryURL
    guard dictPackBuildIsValid(srcBuild) else { return }
    guard let entries = try? fm.contentsOfDirectory(atPath: srcBuild.path) else { return }
    let targets = [
      appGroupSharedSupportDirectoryURL.appendingPathComponent("build", isDirectory: true),
      appGroupUserDataDirectoryURL.appendingPathComponent("build", isDirectory: true),
    ]
    var applied = 0
    for target in targets {
      do {
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for name in entries {
          if name == "hamster.plist" { continue }
          let src = srcBuild.appendingPathComponent(name)
          var isDirectory: ObjCBool = false
          guard fm.fileExists(atPath: src.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
          let dst = target.appendingPathComponent(name)
          if fm.fileExists(atPath: dst.path) {
            try fm.removeItem(at: dst)
          }
          try fm.copyItem(at: src, to: dst)
          applied += 1
        }
      } catch {
        Logger.statistics.error("dict pack overlay failed for \(target.path): \(error.localizedDescription)")
      }
    }
    if applied > 0 {
      Logger.statistics.info("dict pack overlay applied \(applied) file copies")
    }
  }
}
