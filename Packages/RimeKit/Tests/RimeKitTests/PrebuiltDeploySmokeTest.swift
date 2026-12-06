//
//  PrebuiltDeploySmokeTest.swift
//
//  v3 冒烟：键盘进程内不再跑 librime 部署，改吃构建期预编译的 .bin。
//  本测试用极小夹具词库走 App 自己的代码路径验证两件事：
//  1. 维护模式部署能产出 .bin（夹具自部署，证明测试链路本身是通的）；
//  2. 换一个全新的 user 目录、只给 prebuilt_data_dir、不用维护模式
//     启动引擎，能选方案、能出候选——即键盘 v3 的启动方式成立，
//     且 user 目录里不会被偷偷重编出一份 .bin。
//  另有一个环境门控测试：CI 把 macOS 部署器（与 App 同版 librime 的
//  macOS 切片所链）产出的真实 SharedSupport 解压后用
//  HAMSTER_PREBUILT_SHARED_DIR 指进来，验证 macOS 上编译的 .bin
//  能被 iOS（模拟器）这份 librime 直接加载出候选——跨平台产物兼容性
//  的实证，不靠推测。本地没有这个环境变量时该测试跳过。
//

import XCTest

@testable import RimeKit

final class PrebuiltDeploySmokeTest: XCTestCase {
  private var rootDir: URL!
  private var sharedDir: URL!
  private var userDir: URL!

  override func setUpWithError() throws {
    let fm = FileManager.default
    rootDir = fm.temporaryDirectory.appendingPathComponent("PrebuiltDeploySmokeTest-\(UUID().uuidString)")
    sharedDir = rootDir.appendingPathComponent("shared")
    userDir = rootDir.appendingPathComponent("user")
    try fm.createDirectory(at: sharedDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: userDir, withIntermediateDirectories: true)
    try writeFixture()
  }

  override func tearDownWithError() throws {
    Rime.shared.shutdown()
    if let rootDir {
      try? FileManager.default.removeItem(at: rootDir)
    }
    rootDir = nil
  }

  private func writeFixture() throws {
    let defaultYaml = """
    config_version: "1.0"
    schema_list:
      - schema: mini
    """
    let schemaYaml = """
    schema:
      schema_id: mini
      name: Mini
      version: "1.0"

    engine:
      processors:
        - key_binder
        - speller
        - selector
        - navigator
        - express_editor
      segmentors:
        - abc_segmentor
        - fallback_segmentor
      translators:
        - table_translator
      filters:
        - uniquifier

    speller:
      alphabet: zyxwvutsrqponmlkjihgfedcba
      delimiter: " '"

    translator:
      dictionary: mini
    """
    let dictYaml = """
    ---
    name: mini
    version: "1.0"
    sort: by_weight
    use_preset_vocabulary: false
    ...

    你好\tnihao\t100
    你\tni\t90
    好\thao\t80
    中文\tzhongwen\t70
    """
    try defaultYaml.write(to: sharedDir.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
    try schemaYaml.write(to: sharedDir.appendingPathComponent("mini.schema.yaml"), atomically: true, encoding: .utf8)
    try dictYaml.write(to: sharedDir.appendingPathComponent("mini.dict.yaml"), atomically: true, encoding: .utf8)
  }

  private func typeAndCollectCandidates(_ input: String) -> [String] {
    for ch in input {
      XCTAssertTrue(Rime.shared.inputKey(String(ch)), "inputKey failed for \(ch)")
    }
    return Rime.shared.candidateList().map { $0.text }
  }

  /// 夹具自部署 + 预编译产物无部署加载，两段都走 RimeKit 的公开 API。
  func testPrebuiltBinsLoadWithoutMaintenance() throws {
    // 第一段：维护模式部署（与主 App deployment() 同一条路径），产出 .bin。
    let deployTraits = Rime.createTraits(sharedSupportDir: sharedDir.path, userDataDir: userDir.path)
    Rime.shared.start(deployTraits, maintenance: true, fullCheck: true)
    let stagingBuild = userDir.appendingPathComponent("build")
    XCTAssertTrue(FileManager.default.fileExists(atPath: stagingBuild.appendingPathComponent("mini.table.bin").path),
                  "maintenance deploy did not produce mini.table.bin")
    XCTAssertTrue(FileManager.default.fileExists(atPath: stagingBuild.appendingPathComponent("mini.prism.bin").path),
                  "maintenance deploy did not produce mini.prism.bin")
    Rime.shared.shutdown()

    // 第二段：全新 user 目录 + 只给 prebuilt，不跑维护模式，必须能出候选。
    let freshUser = rootDir.appendingPathComponent("user2")
    try FileManager.default.createDirectory(at: freshUser, withIntermediateDirectories: true)
    let traits = Rime.createTraits(
      sharedSupportDir: sharedDir.path,
      userDataDir: freshUser.path,
      prebuiltDataDir: stagingBuild.path
    )
    Rime.shared.start(traits)
    XCTAssertTrue(Rime.shared.setSchema("mini"), "setSchema(mini) failed with prebuilt-only data")
    let candidates = typeAndCollectCandidates("nihao")
    XCTAssertTrue(candidates.contains("你好"), "expected 你好 in candidates, got \(candidates)")
    // 反证：没有偷偷重编——新 user 目录里不该出现词库 .bin。
    XCTAssertFalse(FileManager.default.fileExists(
      atPath: freshUser.appendingPathComponent("build/mini.table.bin").path),
      "engine recompiled the dictionary into the fresh user dir instead of using prebuilt data")
    Rime.shared.shutdown()
  }

  /// CI 交叉验证：macOS 部署器产出的真实预编译数据（雾凇全量词库），
  /// iOS 侧不用维护模式直接加载，26 键与九键都要出候选。
  func testCIBuiltPrebuiltDataLoadsWithoutMaintenance() throws {
    let env = ProcessInfo.processInfo.environment["HAMSTER_PREBUILT_SHARED_DIR"]
    try XCTSkipUnless(env != nil && !(env!.isEmpty),
                      "HAMSTER_PREBUILT_SHARED_DIR not set; CI cross-check skipped")
    let ciShared = URL(fileURLWithPath: env!)
    let ciBuild = ciShared.appendingPathComponent("build")
    XCTAssertTrue(FileManager.default.fileExists(atPath: ciBuild.appendingPathComponent("rime_ice.table.bin").path),
                  "CI prebuilt dir lacks rime_ice.table.bin: \(ciBuild.path)")
    XCTAssertTrue(FileManager.default.fileExists(atPath: ciBuild.appendingPathComponent("rime_ice.prism.bin").path),
                  "CI prebuilt dir lacks rime_ice.prism.bin")

    let freshUser = rootDir.appendingPathComponent("ci-user")
    try FileManager.default.createDirectory(at: freshUser, withIntermediateDirectories: true)
    let traits = Rime.createTraits(
      sharedSupportDir: ciShared.path,
      userDataDir: freshUser.path,
      prebuiltDataDir: ciBuild.path
    )
    Rime.shared.start(traits)

    XCTAssertTrue(Rime.shared.setSchema("rime_ice"), "setSchema(rime_ice) failed on CI prebuilt data")
    var candidates = typeAndCollectCandidates("nihao")
    XCTAssertTrue(candidates.contains("你好"), "rime_ice: expected 你好, got \(candidates)")

    Rime.shared.cleanComposition()
    XCTAssertTrue(Rime.shared.setSchema("t9"), "setSchema(t9) failed on CI prebuilt data")
    candidates = typeAndCollectCandidates("64426")
    XCTAssertTrue(candidates.contains("你好"), "t9: expected 你好 for 64426, got \(candidates)")
    Rime.shared.shutdown()
  }

  /// CI 诊断/回归：英文联想（melt_eng）的布局分工（3.2.18 起）。
  /// rime_ice（26 键）喂字母 the/hello/word，断言英文原词仍在列；
  /// t9（九键）按皇上定调摘掉英文联想：喂 843 断言英文 'the' 不出、
  /// 喂 64426 断言首位仍是「你好」（中文候选与排序不受影响）。
  /// 全量候选（前 200 个）经 NSLog 打进 CI 日志留证。
  /// 历史背景见 v4/v5：双棱镜曾让九键与 26 键同时有英文联想，
  /// 3.2.18 起九键只留中文，英文联想归 26 键中文与英文布局（前端）。
  func testCIBuiltEnglishAssociation() throws {
    let env = ProcessInfo.processInfo.environment["HAMSTER_PREBUILT_SHARED_DIR"]
    try XCTSkipUnless(env != nil && !(env!.isEmpty),
                      "HAMSTER_PREBUILT_SHARED_DIR not set; CI cross-check skipped")
    let ciShared = URL(fileURLWithPath: env!)
    let ciBuild = ciShared.appendingPathComponent("build")

    let freshUser = rootDir.appendingPathComponent("en-user")
    try FileManager.default.createDirectory(at: freshUser, withIntermediateDirectories: true)
    let traits = Rime.createTraits(
      sharedSupportDir: ciShared.path,
      userDataDir: freshUser.path,
      prebuiltDataDir: ciBuild.path
    )
    Rime.shared.start(traits)

    func candidates(_ schema: String, _ input: String) -> [String] {
      XCTAssertTrue(Rime.shared.setSchema(schema), "setSchema(\(schema)) failed")
      Rime.shared.cleanComposition()
      for ch in input {
        XCTAssertTrue(Rime.shared.inputKey(String(ch)), "inputKey failed for \(ch)")
      }
      let all = Rime.shared.candidateListWithIndex(index: 0, andCount: 200).map { $0.text }
      NSLog("%@", "ENGLISH-ASSOC schema=\(schema) input=\(input) count=\(all.count): \(all.joined(separator: " | "))")
      Rime.shared.cleanComposition()
      return all
    }

    let theIce = candidates("rime_ice", "the")
    XCTAssertTrue(theIce.contains("the"), "rime_ice: expected English candidate 'the', got \(theIce)")
    let helloIce = candidates("rime_ice", "hello")
    XCTAssertTrue(helloIce.contains("hello"), "rime_ice: expected English candidate 'hello', got \(helloIce)")
    let wordIce = candidates("rime_ice", "word")
    XCTAssertTrue(wordIce.contains("word"), "rime_ice: expected English candidate 'word', got \(wordIce)")
    // 3.2.18: 九键摘掉英文联想——843 不再出英文 'the'。
    let t9 = candidates("t9", "843")
    XCTAssertFalse(t9.contains("the"), "t9: English candidate 'the' must NOT appear for 843 since 3.2.18, got \(t9)")
    XCTAssertFalse(t9.isEmpty, "t9: expected Chinese candidates for 843, got none")
    // 九键中文不受影响：64426 首位仍是「你好」。
    let t9Chinese = candidates("t9", "64426")
    XCTAssertEqual(t9Chinese.first, "你好", "t9: expected 你好 first for 64426, got \(t9Chinese)")
    Rime.shared.shutdown()
  }
}
