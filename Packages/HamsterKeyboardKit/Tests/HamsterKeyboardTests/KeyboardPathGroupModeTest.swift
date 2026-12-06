//
//  KeyboardPathGroupModeTest.swift
//
//  组模式全链复现（3.2.14）：3.2.13 真机全新安装后 App Group 已可用、
//  主 App 重新部署回「部署成功」、组里与键盘侧的目录/ build 内容经
//  皇上逐项拍照核对完整（双棱镜齐全、时间戳为 CI 预编译时间），但键盘
//  引擎仍不点火：九宫格只上首字母、无任何候选。无组模式（3.2.12）
//  同一份数据在键盘本地路径下是好的，所以断点只可能在组模式独有的
//  链上：主 App deployment() 产物 → 组内同步 → 键盘组模式 start()。
//  本测试在模拟器里把这条链完整跑一遍并逐步留证：
//  1. 用 AppGroupResolver 的 forceGroup 钩子把组容器指到临时目录
//     （模拟器没有描述文件、选不到真实组；钩子必须先于本进程任何
//     UserDefaults.hamster 访问置位，suite 名用随机值模拟全新安装）；
//  2. 主 App 首启序列：initSandboxUserDataDirectory(unzip) +
//     RimeContext.deployment()，把组内产物清单逐文件打出来核对；
//  3. 把沙盒 Rime/SharedSupport 抹掉模拟键盘自己的空容器，再按
//     KeyboardInputViewController.setupRIME 的真实顺序走组模式
//     start(hasFullAccess: false)，喂 64426 / nihao / hello 断言候选。
//  数据经 HAMSTER_KEYBOARD_RESOURCES_DIR 指向 Resources/SharedSupport
//  （与出货 IPA 同源）；本地未设置时跳过，CI 里跳过视为失败（见校验步）。
//

import Foundation
import XCTest

@testable import HamsterKeyboardKit
import HamsterKit
import RimeKit

final class KeyboardPathGroupModeTest: XCTestCase {
  private var resourcesDir: URL!
  private var groupDir: URL!

  override func setUpWithError() throws {
    let env = ProcessInfo.processInfo.environment["HAMSTER_KEYBOARD_RESOURCES_DIR"]
    try XCTSkipUnless(env != nil && !(env!.isEmpty),
                      "HAMSTER_KEYBOARD_RESOURCES_DIR not set; group-mode chain test skipped")
    resourcesDir = URL(fileURLWithPath: env!)
    for name in [HamsterConstants.inputSchemaZipFile, HamsterConstants.userDataZipFile] {
      XCTAssertTrue(FileManager.default.fileExists(atPath: resourcesDir.appendingPathComponent(name).path),
                    "resources dir lacks \(name): \(resourcesDir!.path)")
    }
    // 强制组：必须先于本进程任何 AppGroupResolver 对外取值 /
    // UserDefaults.hamster 访问。组目录与 suite 名都用随机值，
    // 等价于真机全新安装（组容器空、组 UserDefaults 空）。
    groupDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("HamsterGroupChain-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: groupDir, withIntermediateDirectories: true)
    AppGroupResolver.forcedGroupName = "group.hamster.test.\(UUID().uuidString)"
    AppGroupResolver.forceGroupURL = groupDir
    XCTAssertTrue(AppGroupResolver.isAvailable)
    XCTAssertEqual(FileManager.appGroupUserDataDirectoryURL.path,
                   groupDir.appendingPathComponent("InputSchema/Rime").path)
  }

  override func tearDownWithError() throws {
    AppGroupResolver.forceGroupURL = nil
    if let groupDir { try? FileManager.default.removeItem(at: groupDir) }
  }

  /// 把两个 zip 放进测试宿主 .app 包的 SharedSupport 目录
  /// （initSandbox*Directory 从 Bundle.main 取数，与真机安装包一致）。
  private func stageBundleZips() throws {
    let fm = FileManager.default
    let bundleShared = Bundle.main.bundleURL
      .appendingPathComponent(HamsterConstants.rimeSharedSupportPathName, isDirectory: true)
    if fm.fileExists(atPath: bundleShared.path) { try fm.removeItem(at: bundleShared) }
    try fm.createDirectory(at: bundleShared, withIntermediateDirectories: true)
    for name in [HamsterConstants.inputSchemaZipFile, HamsterConstants.userDataZipFile] {
      try fm.copyItem(at: resourcesDir.appendingPathComponent(name),
                      to: bundleShared.appendingPathComponent(name))
    }
  }

  /// 逐文件清单（相对路径 + 大小），NSLog 留证。
  private func dumpTree(_ root: URL, label: String) {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) else {
      NSLog("DUMP %@: <missing> %@", label, root.path)
      return
    }
    var lines: [String] = []
    for case let url as URL in enumerator {
      let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
      if values?.isDirectory == true { continue }
      let relative = url.path.replacingOccurrences(of: root.path, with: "")
      lines.append("\(relative) (\(values?.fileSize ?? -1))")
    }
    NSLog("DUMP %@ (%@) %d files:\n%@", label, root.path, lines.count, lines.sorted().joined(separator: "\n"))
  }

  /// 核对一个 build 目录里的核心产物（存在且非空），逐项 NSLog 大小。
  private func assertCoreBuildProducts(_ buildDir: URL, label: String, includePlist: Bool) {
    let fm = FileManager.default
    var names = ["default.yaml", "rime_ice.schema.yaml", "t9.schema.yaml",
                 "rime_ice.table.bin", "rime_ice.prism.bin", "rime_ice.reverse.bin",
                 "t9.prism.bin", "melt_eng.prism.bin", "melt_eng.table.bin",
                 "melt_eng_t9.prism.bin", "melt_eng_t9.table.bin",
                 "melt_eng.schema.yaml", "melt_eng_t9.schema.yaml"]
    if includePlist { names.append("hamster.plist") }
    for name in names {
      let url = buildDir.appendingPathComponent(name)
      let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
      NSLog("BUILD-PRODUCT %@/%@: %@", label, name, size.map { "\($0.intValue)" } ?? "MISSING")
      XCTAssertNotNil(size, "\(label) missing \(name)")
      XCTAssertGreaterThan(size?.intValue ?? 0, 0, "\(label) empty \(name)")
    }
    // 组路径与无组路径的数据分岔点留证：主 App 部署会给 rime_ice 源方案
    // 打整句文法模型补丁（.gram 并不随包），编译后方案是否带着 grammar 段。
    let compiled = buildDir.appendingPathComponent("rime_ice.schema.yaml")
    if let text = try? String(contentsOf: compiled, encoding: .utf8) {
      NSLog("BUILD-PRODUCT %@: compiled rime_ice.schema.yaml has grammar section = %@, wanxiang ref = %@",
            label, text.contains("\ngrammar:") ? "YES" : "NO", text.contains("wanxiang") ? "YES" : "NO")
    }
  }

  @MainActor
  func testGroupModeChain() async throws {
    let fm = FileManager.default
    try stageBundleZips()

    // ---------- 阶段 1：主 App 首启 + 部署 ----------
    for dir in [FileManager.sandboxSharedSupportDirectory, FileManager.sandboxUserDataDirectory] {
      if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }
    try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
    var configuration = (try? HamsterConfigurationRepositories.shared.loadConfiguration()) ?? HamsterConfiguration()
    let appContext = RimeContext()
    try appContext.deployment(configuration: &configuration)
    NSLog("GROUP-CHAIN phase1 deployment done; app schemas=%@ select=%@ current=%@",
          appContext.schemas.map { $0.schemaId }.joined(separator: ","),
          appContext.selectSchemas.map { $0.schemaId }.joined(separator: ","),
          appContext.currentSchema?.schemaId ?? "nil")

    let groupUser = FileManager.appGroupUserDataDirectoryURL
    let groupShared = FileManager.appGroupSharedSupportDirectoryURL
    dumpTree(groupUser, label: "GROUP Rime")
    dumpTree(groupShared.appendingPathComponent("build", isDirectory: true), label: "GROUP SharedSupport/build")
    assertCoreBuildProducts(groupUser.appendingPathComponent("build", isDirectory: true),
                            label: "GROUP Rime/build", includePlist: true)
    XCTAssertTrue(FileManager.appGroupHasDeployedBuild, "group has no deployed build after app deployment")

    // ---------- 阶段 2：键盘（自己的空容器）组模式启动 ----------
    // 键盘容器与主 App 沙盒在真机是两个容器；同进程复现里把沙盒
    // Rime/SharedSupport 抹掉，只留组内产物，模拟键盘空容器首启。
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.sandboxSharedSupportDirectory] {
      if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }
    UserDefaults.standard.removeObject(forKey: "hamster.keyboard.rimeBuildSignature")
    UserDefaults.standard.removeObject(forKey: "hamster.keyboard.userDictRestoreChecked.v1")

    // 与 KeyboardInputViewController.setupRIME 相同的调用顺序。
    do {
      let synced = try FileManager.syncAppGroupRimeBuildToSandbox()
      NSLog("GROUP-CHAIN syncAppGroupRimeBuildToSandbox -> %@", synced ? "copied" : "skipped (signature)")
    } catch {
      NSLog("GROUP-CHAIN syncAppGroupRimeBuildToSandbox threw: %@", error.localizedDescription)
    }
    dumpTree(FileManager.sandboxUserDataDirectory, label: "KEYBOARD SANDBOX Rime after sync")

    let keyboardContext = KeyboardContext()
    keyboardContext.reloadHamsterConfiguration()
    let rimeContext = RimeContext()
    await rimeContext.start(hasFullAccess: false)
    NSLog("GROUP-CHAIN after start: running=%@ statusSchema=%@, context schemas=%@ select=%@ current=%@",
          rimeContext.isRunning ? "YES" : "NO",
          rimeContext.isRunning ? Rime.shared.status().schemaId : "<no session>",
          rimeContext.schemas.map { $0.schemaId }.joined(separator: ","),
          rimeContext.selectSchemas.map { $0.schemaId }.joined(separator: ","),
          rimeContext.currentSchema?.schemaId ?? "nil")
    keyboardContext.reloadHamsterConfiguration()
    keyboardContext.refreshInitialKeyboardTypeFromConfiguration()
    let simplifiedKey = keyboardContext.hamsterConfiguration?.rime?.keyValueOfSwitchSimplifiedAndTraditional ?? ""
    rimeContext.syncTraditionalSimplifiedChineseMode(simplifiedModeKey: simplifiedKey)

    func typeAndCollect(_ text: String) -> [String] {
      for ch in text {
        XCTAssertTrue(rimeContext.tryHandleInputText(String(ch)), "input not handled: \(ch)")
      }
      let all = rimeContext.candidateListLimit(index: 0, highlightIndex: 0, count: 200).map { $0.text }
      let statusSchema = rimeContext.isRunning ? Rime.shared.status().schemaId : "<no session>"
      NSLog("%@", "GROUP-CHAIN input=\(text) statusSchema=\(statusSchema) count=\(all.count): \(all.prefix(30).joined(separator: " | "))")
      return all
    }

    // 九宫格（真机默认布局）：64426 应出「你好」。
    _ = rimeContext.syncT9Schema(nineGrid: true)
    let t9 = typeAndCollect("64426")
    XCTAssertTrue(rimeContext.isRunning, "engine not running after first input via group-mode keyboard path")
    XCTAssertTrue(t9.contains("你好"), "group-mode t9: expected 你好 for 64426, got \(t9.prefix(30))")
    rimeContext.reset()

    // 26 键：nihao 出「你好」、hello 出 hello。
    _ = rimeContext.syncT9Schema(nineGrid: false)
    let nihao = typeAndCollect("nihao")
    XCTAssertTrue(nihao.contains("你好"), "group-mode rime_ice: expected 你好, got \(nihao.prefix(30))")
    rimeContext.reset()
    let hello = typeAndCollect("hello")
    XCTAssertTrue(hello.contains("hello"), "group-mode rime_ice: expected 'hello', got \(hello.prefix(30))")
    rimeContext.reset()
    rimeContext.shutdown()
  }
}
