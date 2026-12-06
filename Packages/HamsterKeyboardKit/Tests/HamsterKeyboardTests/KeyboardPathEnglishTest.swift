//
//  KeyboardPathEnglishTest.swift
//
//  键盘层复现（3.2.13）：v4 的 RimeKit 引擎级测试已证明 CI 预编译数据下
//  rime_ice 打 hello 出 hello，但真机全新安装后 26 键仍无英文候选。
//  引擎级测试绕过了键盘自己的启动路径（RimeContext 的沙盒 traits、
//  本地数据准备、配置重读、syncT9Schema 切换）。本测试在模拟器里按
//  KeyboardInputViewController.setupRIME 的真实调用方式走 RimeContext：
//  强制 App Group 不可用（与侧载真机一致）、把 CI 同一次构建生成的
//  两个方案 zip 放进「宿主 .app 包」的 SharedSupport 目录让
//  prepareKeyboardLocalRimeData 走真路备进键盘沙盒、
//  start(hasFullAccess: false)、重读配置、syncT9Schema(false) 落到
//  26 键后喂 hello/the 查候选，再 syncT9Schema(true) 喂九键对照。
//  3.2.18 起九键摘掉英文联想：843 不出 'the'、64426 首位仍是「你好」；
//  26 键中文的英文联想（melt_eng 字母棱镜）原样保留，本测试防误伤。
//  数据经 HAMSTER_KEYBOARD_RESOURCES_DIR 指向 Resources/SharedSupport
//  （与出货 IPA 同源）；本地未设置时跳过，CI 里跳过视为失败（见校验步）。
//

import Foundation
import XCTest
import ZIPFoundation

@testable import HamsterKeyboardKit
import HamsterKit

final class KeyboardPathEnglishTest: XCTestCase {
  private var resourcesDir: URL!

  override func setUpWithError() throws {
    // 必须先于本进程任何 AppGroupResolver 对外取值 / UserDefaults.hamster
    // 访问：与侧载真机一致，强制走「组不可用」的键盘本地数据路径。
    AppGroupResolver.forceUnavailable = true
    let env = ProcessInfo.processInfo.environment["HAMSTER_KEYBOARD_RESOURCES_DIR"]
    try XCTSkipUnless(env != nil && !(env!.isEmpty),
                      "HAMSTER_KEYBOARD_RESOURCES_DIR not set; keyboard-path test skipped")
    resourcesDir = URL(fileURLWithPath: env!)
    for name in [HamsterConstants.inputSchemaZipFile, HamsterConstants.userDataZipFile] {
      XCTAssertTrue(FileManager.default.fileExists(atPath: resourcesDir.appendingPathComponent(name).path),
                    "resources dir lacks \(name): \(resourcesDir!.path)")
    }
    // 清掉以往运行留下的本地部署签名/失败标记，保证 prepare 真跑一遍。
    UserDefaults.standard.removeObject(forKey: FileManager.keyboardLocalDeploySignatureKey)
    UserDefaults.standard.removeObject(forKey: FileManager.keyboardLocalPrepareFailureSignatureKey)
  }

  /// 把两个 zip 备进键盘能拿到的位置，返回是否走通了「宿主包」真路。
  /// 真路：zip 放进 Bundle.main（测试宿主 .app 包）的 SharedSupport 目录，
  /// prepareKeyboardLocalRimeData 正是从这里取数解压进沙盒——与真机
  /// 全新安装时键盘弹出所走的路径一致。
  /// 退回路：宿主包目录不可写时，手动把 prepare 的文件活先做掉
  /// （解压两 zip 进沙盒 + 生成 hamster.plist）；prepare 在 start 里会
  /// 因定位不到宿主包而记失败标记后返回，start 随后用预备好的沙盒
  /// 数据照常启动，traits 构造、选方案、输入与候选环节与真路一致。
  private func stageData() throws -> Bool {
    let fm = FileManager.default
    let bundleShared = Bundle.main.bundleURL
      .appendingPathComponent(HamsterConstants.rimeSharedSupportPathName, isDirectory: true)
    do {
      if fm.fileExists(atPath: bundleShared.path) { try fm.removeItem(at: bundleShared) }
      try fm.createDirectory(at: bundleShared, withIntermediateDirectories: true)
      for name in [HamsterConstants.inputSchemaZipFile, HamsterConstants.userDataZipFile] {
        try fm.copyItem(at: resourcesDir.appendingPathComponent(name),
                        to: bundleShared.appendingPathComponent(name))
      }
      // 清空沙盒，让 prepare 从零备数（与真机全新安装一致）。
      for dir in [FileManager.sandboxSharedSupportDirectory, FileManager.sandboxUserDataDirectory] {
        if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
      }
      return true
    } catch {
      NSLog("KeyboardPathEnglishTest: bundle staging failed (\(error.localizedDescription)); falling back to sandbox pre-staging")
    }

    for dir in [FileManager.sandboxSharedSupportDirectory, FileManager.sandboxUserDataDirectory] {
      if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }
    try fm.createDirectory(at: FileManager.sandboxSharedSupportDirectory, withIntermediateDirectories: true)
    try fm.createDirectory(at: FileManager.sandboxUserDataDirectory, withIntermediateDirectories: true)
    try fm.unzipItem(at: resourcesDir.appendingPathComponent(HamsterConstants.inputSchemaZipFile),
                     to: FileManager.sandboxSharedSupportDirectory)
    try fm.unzipItem(at: resourcesDir.appendingPathComponent(HamsterConstants.userDataZipFile),
                     to: FileManager.sandboxUserDataDirectory)
    let configuration = (try? HamsterConfigurationRepositories.shared.loadConfiguration()) ?? HamsterConfiguration()
    let buildDir = FileManager.sandboxUserDataDirectory.appendingPathComponent("build", isDirectory: true)
    try fm.createDirectory(at: buildDir, withIntermediateDirectories: true)
    try HamsterConfigurationRepositories.shared.saveToPropertyList(
      config: configuration, path: buildDir.appendingPathComponent("hamster.plist"))
    return false
  }

  @MainActor
  func testKeyboardPathEnglishAssociation() async throws {
    let viaBundle = try stageData()
    NSLog("KeyboardPathEnglishTest: staged via host bundle = \(viaBundle)")

    // 与 KeyboardInputViewController.setupRIME 相同的调用顺序。
    let keyboardContext = KeyboardContext()
    keyboardContext.reloadHamsterConfiguration() // 出现时先重读（此时 plist 可能还没有）
    let rimeContext = RimeContext()
    await rimeContext.start(hasFullAccess: false)
    // 注意：RimeKit 的 session 是懒创建的（start 里 createSession 那行
    // 被注释掉，首次 setSchema/按键时才建），start 返回瞬间 isRunning
    // 恒为 false，不能在这里断言引擎已运行——以候选为准（下方 nihao 后验）。
    keyboardContext.reloadHamsterConfiguration() // start 备好数据后重读（plist 已生成）
    keyboardContext.refreshInitialKeyboardTypeFromConfiguration()
    let simplifiedKey = keyboardContext.hamsterConfiguration?.rime?.keyValueOfSwitchSimplifiedAndTraditional ?? ""
    rimeContext.syncTraditionalSimplifiedChineseMode(simplifiedModeKey: simplifiedKey)

    func typeAndCollect(_ text: String) -> [String] {
      for ch in text {
        XCTAssertTrue(rimeContext.tryHandleInputText(String(ch)), "input not handled: \(ch)")
      }
      let all = rimeContext.candidateListLimit(index: 0, highlightIndex: 0, count: 200).map { $0.text }
      NSLog("%@", "KEYBOARD-PATH input=\(text) count=\(all.count): \(all.joined(separator: " | "))")
      return all
    }

    // 26 键（中文主键盘）：控制器对该类型调 syncT9Schema(false)。
    _ = rimeContext.syncT9Schema(nineGrid: false)
    let nihao = typeAndCollect("nihao")
    XCTAssertTrue(rimeContext.isRunning, "RimeContext engine is not running after first input via the keyboard path")
    XCTAssertTrue(nihao.contains("你好"), "keyboard path rime_ice: expected 你好, got \(nihao)")
    rimeContext.reset()
    let hello = typeAndCollect("hello")
    XCTAssertTrue(hello.contains("hello"), "keyboard path rime_ice: expected English candidate 'hello', got \(hello)")
    rimeContext.reset()
    let the = typeAndCollect("the")
    XCTAssertTrue(the.contains("the"), "keyboard path rime_ice: expected English candidate 'the', got \(the)")
    rimeContext.reset()

    // 九键对照（3.2.18）：syncT9Schema(true) 后九键只有中文联想——
    // 64426 首位仍是「你好」，843 不再出英文 'the'。
    _ = rimeContext.syncT9Schema(nineGrid: true)
    let t9Chinese = typeAndCollect("64426")
    XCTAssertEqual(t9Chinese.first, "你好", "keyboard path t9: expected 你好 first for 64426, got \(t9Chinese)")
    rimeContext.reset()
    let t9 = typeAndCollect("843")
    XCTAssertFalse(t9.contains("the"), "keyboard path t9: English candidate 'the' must NOT appear for 843 since 3.2.18, got \(t9)")
    XCTAssertFalse(t9.isEmpty, "keyboard path t9: expected Chinese candidates for 843, got none")
    rimeContext.reset()
    rimeContext.shutdown()
  }
}
