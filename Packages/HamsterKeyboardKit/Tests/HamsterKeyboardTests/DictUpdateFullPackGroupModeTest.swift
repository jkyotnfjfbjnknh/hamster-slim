//
//  DictUpdateFullPackGroupModeTest.swift
//
//  瘦身版与全量词库包的衔接（3.2.17）：出货包内只编核心词库，
//  全量词库靠词库更新通道补齐。本链测在组模式全链上验三段：
//  1. 瘦身版全新安装：核心词库可打（nihao 出「你好」），但只有
//     全量包才有的低频词打不出（核心集边界）；
//  2. 应用全量词库包（CI 用 --dict-profile full 另建的真实全量
//     数据打包，版本 20261207.901）：检查 → 下载 → 校验 → 安装
//     → 重新部署后，低频词恢复、nihao 不回归、组内词库表变大；
//  3. 覆盖安装模拟（把沙盒数据按出货包重新备数再部署，组内已装
//     词库包保留）：overlay 应把全量词库盖回，低频词不回退。
//  传输层用 stub 直供本地夹具，全程不发真实网络请求。
//

import Foundation
import XCTest

@testable import HamsterKeyboardKit
import HamsterKit
import RimeKit

private final class FullPackFixtureTransport: DictUpdateTransport {
  var manifestData: Data?
  var packFile: URL?
  private(set) var downloadCount = 0

  func fetchData(from url: URL) async throws -> Data {
    guard let manifestData else { throw DictUpdateError.transportFailed("fixture: no manifest") }
    return manifestData
  }

  func downloadFile(from url: URL) async throws -> URL {
    downloadCount += 1
    guard let packFile else { throw DictUpdateError.transportFailed("fixture: no pack") }
    let dst = FileManager.default.temporaryDirectory
      .appendingPathComponent("FullPackFixture-\(UUID().uuidString).zip")
    try FileManager.default.copyItem(at: packFile, to: dst)
    return dst
  }
}

final class DictUpdateFullPackGroupModeTest: XCTestCase {
  private var resourcesDir: URL!
  private var fullFixtureDir: URL!
  private var groupDir: URL!
  // 只有全量词库（ext/tencent）才有的低频词，与 RimeKit
  // CoreDictBoundaryTest 的探针名单一致（出处与行为均已实测）。
  private let lowFreqProbes: [(input: String, word: String)] = [
    ("masike", "马斯克"),
    ("kekedala", "可克达拉"),
  ]

  override func setUpWithError() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["HAMSTER_KEYBOARD_RESOURCES_DIR"] != nil && env["HAMSTER_DICT_FULL_FIXTURE_DIR"] != nil,
                      "HAMSTER_KEYBOARD_RESOURCES_DIR / HAMSTER_DICT_FULL_FIXTURE_DIR not set; full-pack chain test skipped")
    resourcesDir = URL(fileURLWithPath: env["HAMSTER_KEYBOARD_RESOURCES_DIR"]!)
    fullFixtureDir = URL(fileURLWithPath: env["HAMSTER_DICT_FULL_FIXTURE_DIR"]!)
    for name in [HamsterConstants.inputSchemaZipFile, HamsterConstants.userDataZipFile] {
      XCTAssertTrue(FileManager.default.fileExists(atPath: resourcesDir.appendingPathComponent(name).path),
                    "resources dir lacks \(name)")
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: fullFixtureDir.appendingPathComponent("manifest.json").path),
                  "full fixture dir lacks manifest.json")

    groupDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("HamsterFullPackChain-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: groupDir, withIntermediateDirectories: true)
    AppGroupResolver.forceUnavailable = false
    AppGroupResolver.forcedGroupName = "group.hamster.test.\(UUID().uuidString)"
    AppGroupResolver.forceGroupURL = groupDir
    XCTAssertTrue(AppGroupResolver.isAvailable)
    DictUpdateStore.manifestURLString = nil
    DictUpdateStore.installedVersion = nil
    DictUpdateStore.installedPackSHA256 = nil
    DictUpdateStore.installedAt = nil
  }

  override func tearDownWithError() throws {
    AppGroupResolver.forceGroupURL = nil
    DictUpdateStore.manifestURLString = nil
    DictUpdateStore.installedVersion = nil
    DictUpdateStore.installedPackSHA256 = nil
    DictUpdateStore.installedAt = nil
    if let groupDir { try? FileManager.default.removeItem(at: groupDir) }
  }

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

  /// 主 App 部署：沙盒按出货包重新备数后跑完整部署链
  private func appDeploy() throws {
    let fm = FileManager.default
    for dir in [FileManager.sandboxSharedSupportDirectory, FileManager.sandboxUserDataDirectory] {
      if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }
    try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
    var configuration = (try? HamsterConfigurationRepositories.shared.loadConfiguration()) ?? HamsterConfiguration()
    try RimeContext().deployment(configuration: &configuration)
  }

  @MainActor
  private func keyboardCandidates(inputs: [String]) async throws -> [String: [String]] {
    let fm = FileManager.default
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.sandboxSharedSupportDirectory] {
      if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }
    UserDefaults.standard.removeObject(forKey: "hamster.keyboard.rimeBuildSignature")
    UserDefaults.standard.removeObject(forKey: "hamster.keyboard.userDictRestoreChecked.v1")
    _ = try FileManager.syncAppGroupRimeBuildToSandbox()

    let keyboardContext = KeyboardContext()
    keyboardContext.reloadHamsterConfiguration()
    let rimeContext = RimeContext()
    await rimeContext.start(hasFullAccess: false)
    keyboardContext.reloadHamsterConfiguration()
    keyboardContext.refreshInitialKeyboardTypeFromConfiguration()
    let simplifiedKey = keyboardContext.hamsterConfiguration?.rime?.keyValueOfSwitchSimplifiedAndTraditional ?? ""
    rimeContext.syncTraditionalSimplifiedChineseMode(simplifiedModeKey: simplifiedKey)
    _ = rimeContext.syncT9Schema(nineGrid: false)

    var results: [String: [String]] = [:]
    for input in inputs {
      for ch in input {
        XCTAssertTrue(rimeContext.tryHandleInputText(String(ch)), "input not handled: \(ch)")
      }
      let candidates = rimeContext.candidateListLimit(index: 0, highlightIndex: 0, count: 200).map { $0.text }
      NSLog("FULLPACK-CHAIN input=%@ count=%d head=%@", input, candidates.count, candidates.prefix(10).joined(separator: " | "))
      results[input] = candidates
      rimeContext.reset()
    }
    rimeContext.shutdown()
    return results
  }

  private func groupTableSize() -> Int {
    let url = FileManager.appGroupUserDataDirectoryURL
      .appendingPathComponent("build/rime_ice.table.bin")
    return ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? -1
  }

  private func assertLowFreq(_ results: [String: [String]], present: Bool, stage: String) {
    for probe in lowFreqProbes {
      let top30 = Array((results[probe.input] ?? []).prefix(30))
      if present {
        XCTAssertTrue(top30.contains(probe.word),
                      "\(stage): \(probe.word) should be in top-30 for \(probe.input), got \(top30.prefix(8))")
      } else {
        XCTAssertFalse(top30.contains(probe.word),
                       "\(stage): \(probe.word) should NOT be in core top-30 for \(probe.input), got \(top30.prefix(8))")
      }
    }
  }

  @MainActor
  func testSlimInstallThenFullPackRestoresCoverage() async throws {
    let fm = FileManager.default
    try stageBundleZips()
    let probeInputs = lowFreqProbes.map(\.input) + ["nihao"]

    // ---------- 阶段 1：瘦身版全新安装，核心词库边界 ----------
    try appDeploy()
    let coreTableSize = groupTableSize()
    XCTAssertGreaterThan(coreTableSize, 0)
    XCTAssertNil(DictUpdateStore.installedVersion)
    XCTAssertEqual(DictUpdateStore.currentDictVersion, DictUpdateStore.bundledDictVersion)
    let before = try await keyboardCandidates(inputs: probeInputs)
    XCTAssertTrue(before["nihao"]?.first == "你好", "core: nihao first candidate should be 你好, got \(before["nihao"]?.prefix(5) ?? [])")
    assertLowFreq(before, present: false, stage: "core")

    // ---------- 阶段 2：应用全量词库包，覆盖恢复全量 ----------
    let manifestData = try Data(contentsOf: fullFixtureDir.appendingPathComponent("manifest.json"))
    let manifest = try DictManifestValidation.decodeAndValidate(manifestData)
    let packName = URL(string: manifest.pack.url)?.lastPathComponent ?? "dict-pack.zip"
    let packFile = fullFixtureDir.appendingPathComponent(packName)
    XCTAssertTrue(fm.fileExists(atPath: packFile.path), "full fixture pack missing: \(packName)")

    let transport = FullPackFixtureTransport()
    transport.manifestData = manifestData
    transport.packFile = packFile
    DictUpdateStore.manifestURLString = "https://dict.invalid/manifest.json"
    let engine = DictUpdateEngine(transport: transport)
    let outcome = try await engine.checkForUpdate()
    guard case .updateAvailable(let candidate) = outcome else {
      XCTFail("expected updateAvailable over bundled baseline, got \(outcome)")
      return
    }
    XCTAssertEqual(candidate.manifest.version, manifest.version)
    let downloaded = try await engine.downloadPack(candidate)
    defer { try? fm.removeItem(at: downloaded) }
    let staging = try engine.verifyAndStage(packFile: downloaded, manifest: candidate.manifest)
    defer { try? fm.removeItem(at: staging) }
    try FileManager.installDictPack(
      stagingDir: staging,
      version: candidate.manifest.version,
      sha256: candidate.manifest.pack.sha256
    )
    var configuration = (try? HamsterConfigurationRepositories.shared.loadConfiguration()) ?? HamsterConfiguration()
    try RimeContext().deployment(configuration: &configuration)
    DictUpdateStore.recordInstalled(version: candidate.manifest.version, sha256: candidate.manifest.pack.sha256)
    FileManager.confirmDictPackInstall()
    XCTAssertEqual(DictUpdateStore.installedVersion, manifest.version)

    let fullTableSize = groupTableSize()
    XCTAssertGreaterThan(fullTableSize, coreTableSize,
                         "group table should grow after full pack (core \(coreTableSize) -> full \(fullTableSize))")
    let after = try await keyboardCandidates(inputs: probeInputs)
    XCTAssertTrue(after["nihao"]?.first == "你好", "full: nihao regressed, got \(after["nihao"]?.prefix(5) ?? [])")
    assertLowFreq(after, present: true, stage: "full pack applied")

    // ---------- 阶段 3：覆盖安装瘦身版，已装全量词库不回退 ----------
    try stageBundleZips()
    try appDeploy()
    XCTAssertEqual(DictUpdateStore.installedVersion, manifest.version,
                   "installed full-pack version record lost after re-deploy")
    let afterUpgrade = try await keyboardCandidates(inputs: probeInputs)
    XCTAssertTrue(afterUpgrade["nihao"]?.first == "你好", "after upgrade: nihao regressed")
    assertLowFreq(afterUpgrade, present: true, stage: "after slim re-install over full pack")
  }
}
