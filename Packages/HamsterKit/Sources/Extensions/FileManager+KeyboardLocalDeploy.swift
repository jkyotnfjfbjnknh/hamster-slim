//
//  FileManager+KeyboardLocalDeploy.swift
//
//  键盘本地数据准备（App Group 不可用时的回退）：
//  侧载重签常让主 App 与键盘扩展的 App Group 不通，主 App 在自己沙盒里
//  部署好的 RIME 产物同步不到键盘，键盘引擎拿不到方案、按键原样上屏。
//  此时键盘改从「包含自己的 .app 包」里取内置数据：appex 位于
//  Hamster.app/PlugIns/ 下，包内 SharedSupport/ 有 SharedSupport.zip
//  与 rime-ice.zip（只读），解压到键盘自己的沙盒，再由 RimeContext
//  生成 hamster.plist 并记签名（见 RimeContext.prepareKeyboardLocalDataIfNeeded）。
//  词库 .bin 由 CI 在构建期用与 App 同版的 librime 预编译好、随
//  SharedSupport.zip 一起打包（build/ 子目录），键盘进程内只做文件
//  拷贝，绝不跑 librime 维护部署：v3.2.8 曾在扩展进程里跑全量部署，
//  编译三大词库时内存冲破扩展上限被 jetsam 反复杀死、iOS 回退系统键盘。
//  App Group 可用时这条路完全不走（调用方以 AppGroupResolver.isAvailable 把关）。
//

import Foundation
import OSLog

public extension FileManager {
  // MARK: 宿主 App 包定位

  /// 从某个 bundle URL 推导宿主 .app 包 URL：
  /// appex 的 bundle 是 <App>.app/PlugIns/<Ext>.appex，上溯两级；
  /// 主 App 自己的 bundle 不是 appex，原样返回。纯路径计算，便于单测。
  static func hostAppBundleURL(from bundleURL: URL) -> URL {
    if bundleURL.pathExtension == "appex" {
      return bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    }
    return bundleURL
  }

  /// 在宿主 .app 包里定位 SharedSupport 目录，以其中存在输入方案 zip 为准。
  /// 起点通常是 Bundle.main.bundleURL（键盘进程里是 appex 的 bundle）；
  /// 先看宿主包，再兜底看起点 bundle 自己（主 App 进程/未来布局变化）。
  /// 找不到返回 nil，调用方放弃回退。
  static func resolveHostSharedSupportDirectory(startingAt bundleURL: URL) -> URL? {
    let fm = FileManager.default
    var bases: [URL] = []
    let host = hostAppBundleURL(from: bundleURL)
    bases.append(host)
    if host.standardizedFileURL != bundleURL.standardizedFileURL {
      bases.append(bundleURL)
    }
    for base in bases {
      let dir = base.appendingPathComponent(HamsterConstants.rimeSharedSupportPathName, isDirectory: true)
      let zip = dir.appendingPathComponent(HamsterConstants.inputSchemaZipFile)
      if fm.fileExists(atPath: zip.path) {
        return dir
      }
    }
    return nil
  }

  /// 当前进程可见的宿主包 SharedSupport 目录（键盘进程 = 包含 appex 的 .app 包）。
  static var hostAppSharedSupportDirectory: URL? {
    resolveHostSharedSupportDirectory(startingAt: Bundle.main.bundleURL)
  }

  // MARK: 包内数据签名

  /// 安装包内置 RIME 数据的签名：SharedSupport.zip 与 rime-ice.zip 的
  /// 大小 + 修改时间。覆盖安装新版后 zip 必然变化，签名跟着变。
  /// 宿主包定位失败或文件读不到时返回 nil。
  static func bundledRimeDataSignature() -> String? {
    guard let dir = hostAppSharedSupportDirectory else { return nil }
    let fm = FileManager.default
    var parts: [String] = []
    for name in [HamsterConstants.inputSchemaZipFile, HamsterConstants.userDataZipFile] {
      let url = dir.appendingPathComponent(name)
      guard let attrs = try? fm.attributesOfItem(atPath: url.path),
            let size = (attrs[.size] as? NSNumber)?.uint64Value,
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970
      else { return nil }
      parts.append("\(name):\(size):\(Int(mtime))")
    }
    return parts.joined(separator: "|")
  }

  /// 键盘本地部署成功后记录签名的 key（存键盘自己的 UserDefaults.standard）。
  /// 扩展里不能加存储属性，故用计算属性。
  static var keyboardLocalDeploySignatureKey: String {
    "hamster.keyboard.localDeploySignature.v1"
  }

  /// 键盘沙盒里的本地数据是否已就绪且是当前安装包的数据：
  /// 签名一致、预编译 .bin 已解压到沙盒 SharedSupport/build、
  /// 且 Rime/build/hamster.plist 已生成。任一不满足都要重新备数。
  static var keyboardLocalDeployIsCurrent: Bool {
    guard let signature = bundledRimeDataSignature(),
          UserDefaults.standard.string(forKey: keyboardLocalDeploySignatureKey) == signature
    else { return false }
    guard prebuiltBinariesPresent(inSharedSupportDir: sandboxSharedSupportDirectory) else { return false }
    let plist = sandboxUserDataDirectory.appendingPathComponent("build/hamster.plist")
    return FileManager.default.fileExists(atPath: plist.path)
  }

  /// 某个 SharedSupport 目录里是否带着构建期预编译好的词库产物：
  /// build/ 下同时有 *.table.bin 与 *.prism.bin 才算数（缺一引擎都起不来）。
  static func prebuiltBinariesPresent(inSharedSupportDir dir: URL) -> Bool {
    let buildDir = dir.appendingPathComponent("build", isDirectory: true)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: buildDir.path)) ?? []
    return names.contains { $0.hasSuffix(".table.bin") } && names.contains { $0.hasSuffix(".prism.bin") }
  }

  // MARK: 本地准备失败标记（防崩溃/重试循环）

  /// 本地准备失败时记录包内数据签名的 key（存键盘自己的 UserDefaults.standard）。
  static var keyboardLocalPrepareFailureSignatureKey: String {
    "hamster.keyboard.localPrepareFailureSignature.v1"
  }

  /// 记下「当前这份包内数据本地准备失败过」。签名随包变化才重试，
  /// 避免坏包让每次键盘弹出都重复一遍注定失败的准备流程。
  static func markKeyboardLocalPrepareFailed() {
    UserDefaults.standard.set(bundledRimeDataSignature() ?? "unavailable",
                              forKey: keyboardLocalPrepareFailureSignatureKey)
  }

  /// 本地准备成功后清掉失败标记。
  static func clearKeyboardLocalPrepareFailure() {
    UserDefaults.standard.removeObject(forKey: keyboardLocalPrepareFailureSignatureKey)
  }

  /// 当前安装包的数据是否已在本地准备上失败过。
  /// 包内签名读不到时只要有标记就算失败（连包内数据都定位不到，不必重试）。
  static var keyboardLocalPrepareFailedForCurrentBundle: Bool {
    guard let stored = UserDefaults.standard.string(forKey: keyboardLocalPrepareFailureSignatureKey)
    else { return false }
    guard let signature = bundledRimeDataSignature() else { return true }
    return stored == signature
  }

  /// 本地部署成功后由调用方记下当前包内数据签名。
  static func storeKeyboardLocalDeploySignature() {
    guard let signature = bundledRimeDataSignature() else { return }
    UserDefaults.standard.set(signature, forKey: keyboardLocalDeploySignatureKey)
  }

  // MARK: 数据准备（解压 + 保留学习词库）

  /// 学习数据暂存区（整目录替换用户目录前先把词库挪到这里，解压完再放回）。
  private static var keyboardLocalDeployStashDirectory: URL {
    sandboxDirectory.appendingPathComponent("LocalDeployStash", isDirectory: true)
  }

  /// 把 from 目录下的学习词库条目（*.userdb 等，含 sync/ 子目录）与 user.yaml
  /// 挪到 to 下的相同相对路径。overwrite=false 时目标已有同名条目则跳过
  /// （用于把上次中断留在暂存区的词库归位）。
  private static func moveUserDictionaryItems(from: URL, to: URL, overwrite: Bool) throws {
    let fm = FileManager.default
    guard fm.fileExists(atPath: from.path) else { return }
    var items = rimeUserDictionaryItems(in: from)
    let userYaml = from.appendingPathComponent("user.yaml")
    if fm.fileExists(atPath: userYaml.path) { items.append(userYaml) }
    for item in items {
      let relative = item.path.replacingOccurrences(of: from.path, with: "")
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      guard !relative.isEmpty else { continue }
      let target = to.appendingPathComponent(relative)
      if fm.fileExists(atPath: target.path) {
        if overwrite {
          try fm.removeItem(at: target)
        } else {
          continue
        }
      }
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try fm.moveItem(at: item, to: target)
    }
  }

  /// 把安装包内置数据解压到键盘沙盒：
  /// SharedSupport.zip -> 沙盒 SharedSupport（大词库源与构建期预编译的
  /// build/*.bin 都在这边，引擎运行时跨 user_data_dir -> shared_data_dir
  /// 两级解析、编译产物走 prebuilt 回退）；rime-ice.zip -> 沙盒 Rime
  /// 用户目录（方案与小词库）。解压用 ZIPFoundation 逐条目落盘，不整包读内存。
  /// 用户目录整目录替换前先把学习词库挪到暂存区，解压完放回，
  /// 覆盖安装新版重新备数不丢已学到的词。
  /// 本函数只备文件，不跑任何 librime 编译。
  static func prepareKeyboardLocalRimeData() throws {
    let fm = FileManager.default
    guard let hostDir = hostAppSharedSupportDirectory else {
      throw "键盘本地部署：安装包内未找到 SharedSupport 资源"
    }
    let sharedZip = hostDir.appendingPathComponent(HamsterConstants.inputSchemaZipFile)
    let userZip = hostDir.appendingPathComponent(HamsterConstants.userDataZipFile)
    guard fm.fileExists(atPath: sharedZip.path), fm.fileExists(atPath: userZip.path) else {
      throw "键盘本地部署：安装包内缺少方案 zip"
    }

    // 1) SharedSupport：整目录替换。它只是部署输入源，不含用户数据。
    if fm.fileExists(atPath: sandboxSharedSupportDirectory.path) {
      try fm.removeItem(at: sandboxSharedSupportDirectory)
    }
    try fm.createDirectory(at: sandboxSharedSupportDirectory, withIntermediateDirectories: true)
    try fm.unzipItem(at: sharedZip, to: sandboxSharedSupportDirectory)

    // 2) 用户目录：暂存区里若有上次中断留下的词库，先归位；
    //    再把当前词库挪进暂存区，整目录替换、解压，最后放回。
    let userDir = sandboxUserDataDirectory
    let stash = keyboardLocalDeployStashDirectory
    if fm.fileExists(atPath: stash.path), fm.fileExists(atPath: userDir.path) {
      try moveUserDictionaryItems(from: stash, to: userDir, overwrite: false)
    }
    try? fm.removeItem(at: stash)
    try moveUserDictionaryItems(from: userDir, to: stash, overwrite: true)
    if fm.fileExists(atPath: userDir.path) {
      try fm.removeItem(at: userDir)
    }
    try fm.createDirectory(at: userDir, withIntermediateDirectories: true)
    try fm.unzipItem(at: userZip, to: userDir)
    try moveUserDictionaryItems(from: stash, to: userDir, overwrite: true)
    try? fm.removeItem(at: stash)

    Logger.statistics.info("keyboard local rime data prepared from app bundle")
  }
}
