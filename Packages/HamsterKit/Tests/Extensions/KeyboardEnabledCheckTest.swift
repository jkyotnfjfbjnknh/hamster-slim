//
//  KeyboardEnabledCheckTest.swift
//
//  「键盘状态」判读修复（3.2.15）：旧判据把 activeInputModes 的
//  identifier 与写死的 bundle id 全等比对，侧载时 SideStore 重写
//  bundle id 后永远对不上、恒报未启用。新判据（KeyboardEnabledCheck）
//  以已安装 appex 的真实 id 为候选并接受团队后缀形态，本测试覆盖
//  判读逻辑本身（UITextInputMode 部分在真机验）。
//

import Foundation
import XCTest

@testable import HamsterKit

final class KeyboardEnabledCheckTest: XCTestCase {
  private var tempDir: URL!

  override func setUpWithError() throws {
    tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("KeyboardEnabledCheck-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
  }

  /// 造 Fake.app/PlugIns/HamsterKeyboard.appex/Info.plist，bundle id 用给定的（模拟被 SideStore 重写后的）
  private func makeFakeApp(appexBundleID: String) throws -> URL {
    let app = tempDir.appendingPathComponent("Fake.app", isDirectory: true)
    let appex = app.appendingPathComponent("PlugIns/HamsterKeyboard.appex", isDirectory: true)
    try FileManager.default.createDirectory(at: appex, withIntermediateDirectories: true)
    let info: [String: Any] = [
      "CFBundleIdentifier": appexBundleID,
      "CFBundleExecutable": "HamsterKeyboard",
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try data.write(to: appex.appendingPathComponent("Info.plist"))
    return app
  }

  func testInstalledKeyboardBundleIDReadsRewrittenAppex() throws {
    let rewritten = "dev.fuxiao.app.Hamster.HamsterKeyboard.ABC123TEAM"
    let app = try makeFakeApp(appexBundleID: rewritten)
    XCTAssertEqual(KeyboardEnabledCheck.installedKeyboardBundleID(appBundleURL: app), rewritten)

    let candidates = KeyboardEnabledCheck.candidateBundleIDs(appBundleURL: app, mainBundleID: "dev.fuxiao.app.Hamster.ABC123TEAM")
    XCTAssertEqual(candidates.first, rewritten)
    XCTAssertTrue(candidates.contains(KeyboardEnabledCheck.originalKeyboardBundleID))
  }

  func testInstalledKeyboardBundleIDMissingAppex() throws {
    let empty = tempDir.appendingPathComponent("Empty.app", isDirectory: true)
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    XCTAssertNil(KeyboardEnabledCheck.installedKeyboardBundleID(appBundleURL: empty))
  }

  func testIsEnabledExactMatch() {
    XCTAssertTrue(KeyboardEnabledCheck.isEnabled(
      activeModeIdentifiers: ["com.apple.keyboard.emoji", KeyboardEnabledCheck.originalKeyboardBundleID],
      candidateBundleIDs: [KeyboardEnabledCheck.originalKeyboardBundleID]
    ))
  }

  /// 侧载重写形态：名单里的 id = 原 id + "." + 团队标识，只拿写死原文作候选也应判已启用
  func testIsEnabledTeamSuffixedModeID() {
    let suffixed = KeyboardEnabledCheck.originalKeyboardBundleID + ".ABC123TEAM"
    XCTAssertTrue(KeyboardEnabledCheck.isEnabled(
      activeModeIdentifiers: [suffixed],
      candidateBundleIDs: [KeyboardEnabledCheck.originalKeyboardBundleID]
    ))
  }

  func testIsEnabledUnrelatedAndEmpty() {
    XCTAssertFalse(KeyboardEnabledCheck.isEnabled(
      activeModeIdentifiers: ["com.example.other.keyboard"],
      candidateBundleIDs: [KeyboardEnabledCheck.originalKeyboardBundleID]
    ))
    XCTAssertFalse(KeyboardEnabledCheck.isEnabled(
      activeModeIdentifiers: [],
      candidateBundleIDs: [KeyboardEnabledCheck.originalKeyboardBundleID]
    ))
    // 仅前缀相同但不是同一 id 段（无点分隔）不应误判
    XCTAssertFalse(KeyboardEnabledCheck.isEnabled(
      activeModeIdentifiers: [KeyboardEnabledCheck.originalKeyboardBundleID + "Extra"],
      candidateBundleIDs: [KeyboardEnabledCheck.originalKeyboardBundleID]
    ))
  }
}
