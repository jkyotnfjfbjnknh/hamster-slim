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
}
