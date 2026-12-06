//
//  DictUpdateTest.swift
//
//  词库更新（3.2.15）引擎层测试：清单校验、版本比较、地址 https
//  强制、未填地址休眠（传输层零调用）、同版不下载、成功暂存、
//  哈希不符拒绝、安装/overlay/回滚。传输层用 stub 全程离线；
//  组容器用 AppGroupResolver 的 forceGroup 钩子指到临时目录。
//

import Foundation
import XCTest
import ZIPFoundation

@testable import HamsterKit

private final class StubDictTransport: DictUpdateTransport {
  var manifestData: Data?
  var packSourceFile: URL?
  private(set) var fetchCount = 0
  private(set) var downloadCount = 0

  func fetchData(from url: URL) async throws -> Data {
    fetchCount += 1
    guard let manifestData else { throw DictUpdateError.transportFailed("stub: no manifest") }
    return manifestData
  }

  func downloadFile(from url: URL) async throws -> URL {
    downloadCount += 1
    guard let packSourceFile else { throw DictUpdateError.transportFailed("stub: no pack") }
    // 按传输层契约：返回归引擎所有的临时副本，不返回夹具原件
    let dst = FileManager.default.temporaryDirectory
      .appendingPathComponent("StubPack-\(UUID().uuidString).zip")
    try FileManager.default.copyItem(at: packSourceFile, to: dst)
    return dst
  }
}

final class DictUpdateTest: XCTestCase {
  private var tempDir: URL!
  private var groupDir: URL!
  private let fm = FileManager.default

  override func setUpWithError() throws {
    tempDir = fm.temporaryDirectory.appendingPathComponent("DictUpdateTest-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
    groupDir = tempDir.appendingPathComponent("group", isDirectory: true)
    try fm.createDirectory(at: groupDir, withIntermediateDirectories: true)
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
    if let tempDir { try? fm.removeItem(at: tempDir) }
  }

  // MARK: - 夹具

  /// 造一个布局合规的词库包 zip（build/ 含核心产物 + 额外标记文件）
  private func makePackZip(extraFiles: [String: String] = [:]) throws -> URL {
    let root = tempDir.appendingPathComponent("packsrc-\(UUID().uuidString)", isDirectory: true)
    let build = root.appendingPathComponent("build", isDirectory: true)
    try fm.createDirectory(at: build, withIntermediateDirectories: true)
    for name in FileManager.dictPackCoreArtifacts {
      try "core-\(name)".write(to: build.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    for (name, content) in extraFiles {
      try content.write(to: build.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let zip = tempDir.appendingPathComponent("pack-\(UUID().uuidString).zip")
    try fm.zipItem(at: root, to: zip, shouldKeepParent: false)
    return zip
  }

  private func makeStagingDir(extraFiles: [String: String]) throws -> URL {
    let staging = tempDir.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
    let build = staging.appendingPathComponent("build", isDirectory: true)
    try fm.createDirectory(at: build, withIntermediateDirectories: true)
    for name in FileManager.dictPackCoreArtifacts {
      try "core-\(name)".write(to: build.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    for (name, content) in extraFiles {
      try content.write(to: build.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    return staging
  }

  private func manifestData(version: String, packFile: URL, shaOverride: String? = nil) throws -> Data {
    let size = ((try fm.attributesOfItem(atPath: packFile.path))[.size] as? NSNumber)?.int64Value ?? 0
    let sha = try shaOverride ?? DictUpdateEngine.sha256Hex(of: packFile)
    let manifest = DictManifest(format: 1, version: version, pack: .init(url: "pack.zip", sha256: sha, size: size))
    return try JSONEncoder().encode(manifest)
  }

  // MARK: - 清单与版本校验

  func testManifestValidation() throws {
    let pack = try makePackZip()
    let good = try manifestData(version: "20261207.1", packFile: pack)
    let decoded = try DictManifestValidation.decodeAndValidate(good)
    XCTAssertEqual(decoded.version, "20261207.1")

    // format 不认
    let badFormat = try JSONEncoder().encode(DictManifest(format: 2, version: "1.0", pack: .init(url: "p.zip", sha256: String(repeating: "a", count: 64), size: 10)))
    XCTAssertThrowsError(try DictManifestValidation.decodeAndValidate(badFormat)) {
      XCTAssertEqual($0 as? DictUpdateError, .manifestInvalid("不支持的 format：2"))
    }
    // sha 不是 64 位十六进制
    let badSHA = try JSONEncoder().encode(DictManifest(format: 1, version: "1.0", pack: .init(url: "p.zip", sha256: "xyz", size: 10)))
    XCTAssertThrowsError(try DictManifestValidation.decodeAndValidate(badSHA))
    // 声明大小超上限
    let huge = try JSONEncoder().encode(DictManifest(format: 1, version: "1.0", pack: .init(url: "p.zip", sha256: String(repeating: "a", count: 64), size: DictUpdateLimits.maxPackBytes + 1)))
    XCTAssertThrowsError(try DictManifestValidation.decodeAndValidate(huge)) {
      XCTAssertEqual($0 as? DictUpdateError, .packTooLarge(DictUpdateLimits.maxPackBytes + 1))
    }
    // 不是 JSON
    XCTAssertThrowsError(try DictManifestValidation.decodeAndValidate(Data("nope".utf8)))
  }

  func testVersionComparison() {
    XCTAssertEqual(DictManifestValidation.compareVersions("20261207.2", "20261207.1"), .orderedDescending)
    XCTAssertEqual(DictManifestValidation.compareVersions("1.10", "1.9"), .orderedDescending)
    XCTAssertEqual(DictManifestValidation.compareVersions("1.0", "1.0.0"), .orderedSame)
    XCTAssertEqual(DictManifestValidation.compareVersions("1.0", "1.0.1"), .orderedAscending)
    XCTAssertTrue(DictManifestValidation.isNewer("1.0", than: nil))
    XCTAssertFalse(DictManifestValidation.isNewer("1.0", than: "1.0"))
    XCTAssertFalse(DictManifestValidation.isNewer("0.9", than: "1.0"))
  }

  func testAddressValidation() throws {
    XCTAssertThrowsError(try DictManifestValidation.validatedHTTPSURL("http://example.com/manifest.json")) {
      XCTAssertEqual($0 as? DictUpdateError, .httpsRequired)
    }
    XCTAssertThrowsError(try DictManifestValidation.validatedHTTPSURL("not a url")) {
      XCTAssertEqual($0 as? DictUpdateError, .invalidAddress)
    }
    let ok = try DictManifestValidation.validatedHTTPSURL("https://example.com/d/manifest.json")
    XCTAssertEqual(ok.host, "example.com")
    // 相对 pack 地址按清单目录解析
    let pack = try DictManifestValidation.resolvePackURL("pack.zip", relativeTo: ok)
    XCTAssertEqual(pack.absoluteString, "https://example.com/d/pack.zip")
    // pack 地址不许是 http
    XCTAssertThrowsError(try DictManifestValidation.resolvePackURL("http://example.com/p.zip", relativeTo: ok))
  }

  // MARK: - 引擎流程（stub 传输）

  /// 未填地址：功能休眠，传输层零调用
  func testDormantWithoutAddress() async throws {
    let stub = StubDictTransport()
    let engine = DictUpdateEngine(transport: stub)
    do {
      _ = try await engine.checkForUpdate()
      XCTFail("expected noAddress")
    } catch let error as DictUpdateError {
      XCTAssertEqual(error, .noAddress)
    }
    XCTAssertEqual(stub.fetchCount, 0)
    XCTAssertEqual(stub.downloadCount, 0)
  }

  /// 清单版本不高于已装版本：判已是最新，且不下载包
  func testUpToDateSkipsDownload() async throws {
    let pack = try makePackZip()
    let stub = StubDictTransport()
    stub.manifestData = try manifestData(version: "2.0", packFile: pack)
    stub.packSourceFile = pack
    DictUpdateStore.manifestURLString = "https://example.com/manifest.json"
    DictUpdateStore.installedVersion = "2.0"
    let engine = DictUpdateEngine(transport: stub)
    let outcome = try await engine.checkForUpdate()
    XCTAssertEqual(outcome, .upToDate(currentVersion: "2.0"))
    XCTAssertEqual(stub.fetchCount, 1)
    XCTAssertEqual(stub.downloadCount, 0)
  }

  /// 内置基线（3.2.17）：没装过下载词库时，当前版本是内置基线
  /// 20261207.0；清单同为基线版本判已是最新，正式包 20261207.1
  /// 必须判有更新——瘦身版「重度依赖外挂词库」靠这条不被卡死。
  func testBundledBaselineVersion() async throws {
    XCTAssertNil(DictUpdateStore.installedVersion)
    XCTAssertEqual(DictUpdateStore.currentDictVersion, DictUpdateStore.bundledDictVersion)
    XCTAssertEqual(DictUpdateStore.bundledDictVersion, "20261207.0")
    XCTAssertTrue(DictManifestValidation.isNewer("20261207.1", than: DictUpdateStore.currentDictVersion))
    XCTAssertFalse(DictManifestValidation.isNewer("20261207.0", than: DictUpdateStore.currentDictVersion))

    let pack = try makePackZip()
    let stub = StubDictTransport()
    stub.packSourceFile = pack
    DictUpdateStore.manifestURLString = "https://example.com/manifest.json"
    let engine = DictUpdateEngine(transport: stub)

    stub.manifestData = try manifestData(version: DictUpdateStore.bundledDictVersion, packFile: pack)
    let sameOutcome = try await engine.checkForUpdate()
    XCTAssertEqual(sameOutcome, .upToDate(currentVersion: DictUpdateStore.bundledDictVersion))
    XCTAssertEqual(stub.downloadCount, 0)

    stub.manifestData = try manifestData(version: "20261207.1", packFile: pack)
    let newerOutcome = try await engine.checkForUpdate()
    guard case .updateAvailable(let candidate) = newerOutcome else {
      XCTFail("expected updateAvailable for first formal pack over bundled baseline, got \(newerOutcome)")
      return
    }
    XCTAssertEqual(candidate.manifest.version, "20261207.1")
  }

  /// 成功路径：检查 → 下载 → 校验暂存，staging 布局合规且含标记文件
  func testSuccessfulStage() async throws {
    let pack = try makePackZip(extraFiles: ["marker.txt": "marker-a"])
    let stub = StubDictTransport()
    // 版本号须高于内置基线 20261207.0（3.2.17 起检查按基线比较，
    // 旧用的 "2.0" 按点分数值比较反而低于基线，会被判已是最新）
    stub.manifestData = try manifestData(version: "20261207.2", packFile: pack)
    stub.packSourceFile = pack
    DictUpdateStore.manifestURLString = "https://example.com/manifest.json"
    let engine = DictUpdateEngine(transport: stub)

    let outcome = try await engine.checkForUpdate()
    guard case .updateAvailable(let candidate) = outcome else {
      XCTFail("expected updateAvailable, got \(outcome)")
      return
    }
    XCTAssertEqual(candidate.packURL.absoluteString, "https://example.com/pack.zip")
    let packFile = try await engine.downloadPack(candidate)
    defer { try? fm.removeItem(at: packFile) }
    let staging = try engine.verifyAndStage(packFile: packFile, manifest: candidate.manifest)
    defer { try? fm.removeItem(at: staging) }
    XCTAssertTrue(FileManager.dictPackBuildIsValid(staging.appendingPathComponent("build", isDirectory: true)))
    let marker = try String(contentsOf: staging.appendingPathComponent("build/marker.txt"), encoding: .utf8)
    XCTAssertEqual(marker, "marker-a")
    XCTAssertEqual(stub.downloadCount, 1)
  }

  /// 哈希不符：verifyAndStage 抛 .hashMismatch，且不产生 staging 残留
  func testHashMismatchRejected() async throws {
    let pack = try makePackZip()
    let stub = StubDictTransport()
    stub.manifestData = try manifestData(version: "20261207.2", packFile: pack, shaOverride: String(repeating: "0", count: 64))
    stub.packSourceFile = pack
    DictUpdateStore.manifestURLString = "https://example.com/manifest.json"
    let engine = DictUpdateEngine(transport: stub)
    let outcome = try await engine.checkForUpdate()
    guard case .updateAvailable(let candidate) = outcome else {
      XCTFail("expected updateAvailable, got \(outcome)")
      return
    }
    let packFile = try await engine.downloadPack(candidate)
    defer { try? fm.removeItem(at: packFile) }
    XCTAssertThrowsError(try engine.verifyAndStage(packFile: packFile, manifest: candidate.manifest)) {
      XCTAssertEqual($0 as? DictUpdateError, .hashMismatch)
    }
    let leftovers = (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path))?
      .filter { $0.hasPrefix("HamsterDictUpdate-") } ?? []
    XCTAssertTrue(leftovers.isEmpty, "staging leftovers: \(leftovers)")
    XCTAssertFalse(FileManager.installedDictPackIsValid)
  }

  // MARK: - 安装 / overlay / 回滚

  func testInstallOverlayAndRollback() throws {
    let groupSharedBuild = FileManager.appGroupSharedSupportDirectoryURL.appendingPathComponent("build", isDirectory: true)
    let groupRimeBuild = FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("build", isDirectory: true)

    // 装包 A
    let stagingA = try makeStagingDir(extraFiles: ["marker.txt": "A"])
    try FileManager.installDictPack(stagingDir: stagingA, version: "1.0", sha256: String(repeating: "a", count: 64))
    XCTAssertTrue(FileManager.installedDictPackIsValid)
    XCTAssertEqual(FileManager.dictUpdatePackInfo?.version, "1.0")
    XCTAssertEqual(DictUpdateStore.installedVersion, "1.0") // pack-info 回退读取
    for build in [groupSharedBuild, groupRimeBuild] {
      XCTAssertTrue(fm.fileExists(atPath: build.appendingPathComponent("rime_ice.table.bin").path))
      XCTAssertEqual(try String(contentsOf: build.appendingPathComponent("marker.txt"), encoding: .utf8), "A")
    }

    // 模拟重新部署把组 Rime/build 刷回内置版：overlay 应能盖回包 A
    try "bundled".write(to: groupRimeBuild.appendingPathComponent("rime_ice.table.bin"), atomically: true, encoding: .utf8)
    FileManager.applyInstalledDictPackOverlay()
    XCTAssertEqual(try String(contentsOf: groupRimeBuild.appendingPathComponent("rime_ice.table.bin"), encoding: .utf8), "core-rime_ice.table.bin")

    // 装包 B 后回滚：应回到包 A
    let stagingB = try makeStagingDir(extraFiles: ["marker.txt": "B"])
    try FileManager.installDictPack(stagingDir: stagingB, version: "2.0", sha256: String(repeating: "b", count: 64))
    XCTAssertEqual(try String(contentsOf: groupRimeBuild.appendingPathComponent("marker.txt"), encoding: .utf8), "B")
    FileManager.rollbackDictPack()
    XCTAssertEqual(FileManager.dictUpdatePackInfo?.version, "1.0")
    XCTAssertEqual(try String(contentsOf: groupRimeBuild.appendingPathComponent("marker.txt"), encoding: .utf8), "A")

    // 确认安装后 backup 清除
    let stagingB2 = try makeStagingDir(extraFiles: ["marker.txt": "B"])
    try FileManager.installDictPack(stagingDir: stagingB2, version: "2.0", sha256: String(repeating: "b", count: 64))
    FileManager.confirmDictPackInstall()
    XCTAssertFalse(fm.fileExists(atPath: FileManager.dictUpdatePackBackupDirectoryURL.path))
  }

  // MARK: - Store

  func testStoreRoundtrip() {
    DictUpdateStore.manifestURLString = "https://example.com/m.json"
    XCTAssertEqual(DictUpdateStore.manifestURLString, "https://example.com/m.json")
    XCTAssertEqual(DictUpdateStore.manifestURL?.host, "example.com")
    DictUpdateStore.recordInstalled(version: "3.1", sha256: String(repeating: "c", count: 64))
    XCTAssertEqual(DictUpdateStore.installedVersion, "3.1")
    XCTAssertEqual(DictUpdateStore.installedPackSHA256, String(repeating: "c", count: 64))
    XCTAssertNotNil(DictUpdateStore.installedAt)
    DictUpdateStore.manifestURLString = "  "
    XCTAssertNil(DictUpdateStore.manifestURLString)
  }
}
