//
//  DictUpdateGroupModeTest.swift
//
//  词库更新组模式全链（3.2.15）：在 KeyboardPathGroupModeTest 的组
//  模式链上接词库更新全流程——
//  1. 主 App 用内置数据部署，键盘组模式启动，喂标记词拼音应无此词；
//  2. 坏哈希清单：下载被拒（.hashMismatch），组内词库表分毫不动；
//  3. 好清单（CI 夹具脚本用真部署器给 others 词库加了「仓鼠标记词」
//     后重编的词库包）：检查 → 下载 → 校验 → 安装 → 主 App 重新部署
//     → 键盘组模式重启后应能打出「仓鼠标记词」，且 nihao 不回归；
//  4. 再查一次：版本已记录，应判已是最新且不再下载。
//  传输层用 stub 直供本地夹具文件（HAMSTER_DICT_FIXTURE_DIR），
//  全程不发真实网络请求；地址填一个 https 假域名，只过校验层。
//

import Foundation
import XCTest

@testable import HamsterKeyboardKit
import HamsterKit
import RimeKit

private final class FixtureTransport: DictUpdateTransport {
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
      .appendingPathComponent("FixturePack-\(UUID().uuidString).zip")
    try FileManager.default.copyItem(at: packFile, to: dst)
    return dst
  }
}

final class DictUpdateGroupModeTest: XCTestCase {
  private var resourcesDir: URL!
  private var fixtureDir: URL!
  private var groupDir: URL!
  private let markerWord = "仓鼠标记词"
  private let markerPinyin = "cangshubiaojici"

  override func setUpWithError() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["HAMSTER_KEYBOARD_RESOURCES_DIR"] != nil && env["HAMSTER_DICT_FIXTURE_DIR"] != nil,
                      "HAMSTER_KEYBOARD_RESOURCES_DIR / HAMSTER_DICT_FIXTURE_DIR not set; dict update chain test skipped")
    resourcesDir = URL(fileURLWithPath: env["HAMSTER_KEYBOARD_RESOURCES_DIR"]!)
    fixtureDir = URL(fileURLWithPath: env["HAMSTER_DICT_FIXTURE_DIR"]!)
    for name in [HamsterConstants.inputSchemaZipFile, HamsterConstants.userDataZipFile] {
      XCTAssertTrue(FileManager.default.fileExists(atPath: resourcesDir.appendingPathComponent(name).path),
                    "resources dir lacks \(name)")
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureDir.appendingPathComponent("manifest.json").path),
                  "fixture dir lacks manifest.json")

    groupDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("HamsterDictUpdateChain-\(UUID().uuidString)", isDirectory: true)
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

  /// 主 App 部署（与组模式全链测试阶段 1 相同）
  private func appDeploy() throws {
    let fm = FileManager.default
    for dir in [FileManager.sandboxSharedSupportDirectory, FileManager.sandboxUserDataDirectory] {
      if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }
    try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
    var configuration = (try? HamsterConfigurationRepositories.shared.loadConfiguration()) ?? HamsterConfiguration()
    try RimeContext().deployment(configuration: &configuration)
  }

  /// 模拟键盘空容器首启（组模式），喂一组输入，返回各自候选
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
      NSLog("DICT-CHAIN input=%@ count=%d head=%@", input, candidates.count, candidates.prefix(10).joined(separator: " | "))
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

  @MainActor
  func testDictUpdateGroupModeChain() async throws {
    let fm = FileManager.default
    try stageBundleZips()

    // ---------- 阶段 1：内置数据部署，标记词应不存在 ----------
    try appDeploy()
    let bundledTableSize = groupTableSize()
    XCTAssertGreaterThan(bundledTableSize, 0)
    let before = try await keyboardCandidates(inputs: [markerPinyin, "nihao"])
    XCTAssertFalse(before[markerPinyin]?.contains(markerWord) ?? true,
                   "marker word unexpectedly present before update")
    XCTAssertTrue(before["nihao"]?.contains("你好") ?? false, "nihao broken before update")

    // ---------- 阶段 2：坏哈希清单被拒，组内词库不动 ----------
    let fixtureManifestData = try Data(contentsOf: fixtureDir.appendingPathComponent("manifest.json"))
    let fixtureManifest = try DictManifestValidation.decodeAndValidate(fixtureManifestData)
    let packName = URL(string: fixtureManifest.pack.url)?.lastPathComponent ?? "dict-pack.zip"
    let fixturePack = fixtureDir.appendingPathComponent(packName)
    XCTAssertTrue(fm.fileExists(atPath: fixturePack.path), "fixture pack missing: \(packName)")

    let badManifest = DictManifest(
      format: 1, version: fixtureManifest.version,
      pack: .init(url: fixtureManifest.pack.url, sha256: String(repeating: "0", count: 64), size: fixtureManifest.pack.size)
    )
    let badTransport = FixtureTransport()
    badTransport.manifestData = try JSONEncoder().encode(badManifest)
    badTransport.packFile = fixturePack
    DictUpdateStore.manifestURLString = "https://dict.invalid/manifest.json"
    let badEngine = DictUpdateEngine(transport: badTransport)
    let badOutcome = try await badEngine.checkForUpdate()
    guard case .updateAvailable(let badCandidate) = badOutcome else {
      XCTFail("bad-hash stage: expected updateAvailable, got \(badOutcome)")
      return
    }
    let badPackFile = try await badEngine.downloadPack(badCandidate)
    defer { try? fm.removeItem(at: badPackFile) }
    XCTAssertThrowsError(try badEngine.verifyAndStage(packFile: badPackFile, manifest: badCandidate.manifest)) {
      XCTAssertEqual($0 as? DictUpdateError, .hashMismatch)
    }
    XCTAssertEqual(groupTableSize(), bundledTableSize, "group dict table changed after rejected pack")
    XCTAssertFalse(FileManager.installedDictPackIsValid, "rejected pack must not be installed")
    XCTAssertNil(DictUpdateStore.installedVersion)

    // ---------- 阶段 3：好清单全流程更新 ----------
    let transport = FixtureTransport()
    transport.manifestData = fixtureManifestData
    transport.packFile = fixturePack
    let engine = DictUpdateEngine(transport: transport)
    let outcome = try await engine.checkForUpdate()
    guard case .updateAvailable(let candidate) = outcome else {
      XCTFail("expected updateAvailable, got \(outcome)")
      return
    }
    XCTAssertEqual(candidate.manifest.version, fixtureManifest.version)
    let packFile = try await engine.downloadPack(candidate)
    defer { try? fm.removeItem(at: packFile) }
    let staging = try engine.verifyAndStage(packFile: packFile, manifest: candidate.manifest)
    defer { try? fm.removeItem(at: staging) }
    try FileManager.installDictPack(
      stagingDir: staging,
      version: candidate.manifest.version,
      sha256: candidate.manifest.pack.sha256
    )
    // 主 App 重新部署（与设置页更新流程同一条链；部署末尾 overlay 盖回词库包）
    var configuration = (try? HamsterConfigurationRepositories.shared.loadConfiguration()) ?? HamsterConfiguration()
    try RimeContext().deployment(configuration: &configuration)
    DictUpdateStore.recordInstalled(version: candidate.manifest.version, sha256: candidate.manifest.pack.sha256)
    FileManager.confirmDictPackInstall()
    XCTAssertEqual(DictUpdateStore.installedVersion, fixtureManifest.version)
    XCTAssertEqual(transport.downloadCount, 1)

    // ---------- 阶段 4：键盘重启后打出标记词，nihao 不回归 ----------
    let after = try await keyboardCandidates(inputs: [markerPinyin, "nihao"])
    XCTAssertTrue(after[markerPinyin]?.contains(markerWord) ?? false,
                  "marker word missing after update: \(after[markerPinyin]?.prefix(10) ?? [])")
    XCTAssertTrue(after["nihao"]?.contains("你好") ?? false, "nihao regressed after update")

    // ---------- 阶段 5：再查应判已是最新，不再下载 ----------
    let again = try await engine.checkForUpdate()
    XCTAssertEqual(again, .upToDate(currentVersion: fixtureManifest.version))
    XCTAssertEqual(transport.downloadCount, 1)
  }
}
