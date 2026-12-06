//
//  KeyboardLocalDeployTest.swift
//
//  App Group 不可用时键盘本地部署回退的路径逻辑单测：
//  宿主 .app 包定位（appex 上溯两级）与强制无组开关。
//  真正的 RIME 部署在键盘扩展进程里跑，不在单测范围内。
//

@testable import HamsterKit
import XCTest

final class KeyboardLocalDeployTest: XCTestCase {
  /// appex 的 bundle URL 上溯两级得到宿主 .app 包。
  func testHostAppBundleURLFromAppex() {
    let appex = URL(fileURLWithPath: "/var/containers/Bundle/Application/UUID/Hamster.app/PlugIns/HamsterKeyboard.appex")
    let host = FileManager.hostAppBundleURL(from: appex)
    XCTAssertEqual(host.path, "/var/containers/Bundle/Application/UUID/Hamster.app")
  }

  /// 主 App 自己的 bundle（非 appex）原样返回。
  func testHostAppBundleURLFromApp() {
    let app = URL(fileURLWithPath: "/var/containers/Bundle/Application/UUID/Hamster.app")
    XCTAssertEqual(FileManager.hostAppBundleURL(from: app).path, app.path)
  }

  /// 在假的包结构里能定位到宿主包的 SharedSupport（以方案 zip 存在为准），
  /// 且空结构返回 nil。
  func testResolveHostSharedSupportDirectory() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("KeyboardLocalDeployTest-\(UUID().uuidString)")
    let appDir = root.appendingPathComponent("Hamster.app")
    let sharedDir = appDir.appendingPathComponent("SharedSupport")
    let appexDir = appDir.appendingPathComponent("PlugIns/HamsterKeyboard.appex")
    try fm.createDirectory(at: sharedDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: appexDir, withIntermediateDirectories: true)
    fm.createFile(atPath: sharedDir.appendingPathComponent("SharedSupport.zip").path, contents: Data())
    defer { try? fm.removeItem(at: root) }

    let resolved = FileManager.resolveHostSharedSupportDirectory(startingAt: appexDir)
    XCTAssertEqual(resolved?.path, sharedDir.path)

    let empty = root.appendingPathComponent("Empty.app/PlugIns/Empty.appex")
    try fm.createDirectory(at: empty, withIntermediateDirectories: true)
    XCTAssertNil(FileManager.resolveHostSharedSupportDirectory(startingAt: empty))
  }

  /// 强制无组开关打开后，解析器对外一律报无可用组（模拟器里强制走回退路径用）。
  func testForceUnavailableOverride() {
    AppGroupResolver.forceUnavailable = true
    defer { AppGroupResolver.forceUnavailable = false }
    XCTAssertFalse(AppGroupResolver.isAvailable)
    XCTAssertNil(AppGroupResolver.resolvedGroupURL)
    XCTAssertNil(AppGroupResolver.resolvedGroupName)
  }

  /// 预编译产物探测：build/ 下必须同时有 *.table.bin 与 *.prism.bin 才算齐。
  func testPrebuiltBinariesPresentDetection() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("KeyboardLocalDeployTest-\\(UUID().uuidString)")
    let sharedDir = root.appendingPathComponent("SharedSupport")
    let buildDir = sharedDir.appendingPathComponent("build")
    try fm.createDirectory(at: buildDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    XCTAssertFalse(FileManager.prebuiltBinariesPresent(inSharedSupportDir: sharedDir))
    fm.createFile(atPath: buildDir.appendingPathComponent("rime_ice.table.bin").path, contents: Data())
    XCTAssertFalse(FileManager.prebuiltBinariesPresent(inSharedSupportDir: sharedDir))
    fm.createFile(atPath: buildDir.appendingPathComponent("rime_ice.prism.bin").path, contents: Data())
    XCTAssertTrue(FileManager.prebuiltBinariesPresent(inSharedSupportDir: sharedDir))
  }

  /// 失败标记生命周期：没记过时不算失败；记下后当前包算失败；
  /// 清除后恢复。测试宿主的包里没有方案 zip（签名读不到），
  /// 标记逻辑走的是「有标记即算失败」的保守分支。
  func testPrepareFailureMarkerLifecycle() {
    FileManager.clearKeyboardLocalPrepareFailure()
    defer { FileManager.clearKeyboardLocalPrepareFailure() }
    XCTAssertFalse(FileManager.keyboardLocalPrepareFailedForCurrentBundle)
    FileManager.markKeyboardLocalPrepareFailed()
    XCTAssertTrue(FileManager.keyboardLocalPrepareFailedForCurrentBundle)
    FileManager.clearKeyboardLocalPrepareFailure()
    XCTAssertFalse(FileManager.keyboardLocalPrepareFailedForCurrentBundle)
  }

  /// 测试宿主包里定位不到内置方案 zip 时，本地数据不可能算「已就绪」。
  func testLocalDeployNotCurrentWithoutBundledData() {
    XCTAssertNil(FileManager.bundledRimeDataSignature())
    XCTAssertFalse(FileManager.keyboardLocalDeployIsCurrent)
  }
}
