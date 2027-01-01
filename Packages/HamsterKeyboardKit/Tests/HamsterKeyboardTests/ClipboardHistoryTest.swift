//
//  ClipboardHistoryTest.swift
//
//  3.2.66 剪贴板历史：存储纯逻辑（排序/去重/置顶/50 条淘汰/删除删文件）
//  与九键底行「数/符」「历史」键面字号。本机无 Xcode，留待 CI 验证。
//

import Foundation
import XCTest

@testable import HamsterKeyboardKit

final class ClipboardHistoryTest: XCTestCase {
  private func makeContext(liquidGlass: Bool) -> KeyboardContext {
    let keyboard = KeyboardConfiguration(
      useKeyboardType: "chineseNineGrid",
      displayClassifySymbolButton: false,
      displayChineseEnglishSwitchButton: true,
      chineseEnglishSwitchButtonIsOnLeftOfSpaceButton: false,
      enableNineGridOfNumericKeyboard: true,
      liquidGlassStyle: liquidGlass,
      doubaoStyle: false)
    let context = KeyboardContext()
    context.hamsterConfiguration = HamsterConfiguration(keyboard: keyboard)
    context.deviceType = .phone
    context.interfaceOrientation = .portrait
    context.screenSize = CGSize(width: 440, height: 956)
    context.setKeyboardType(.chineseNineGrid)
    return context
  }

  func testBottomRowLabelsAndHistoryFontSize() {
    let context = makeContext(liquidGlass: true)
    XCTAssertEqual(
      KeyboardAction.keyboardType(.numericNineGrid).standardButtonText(for: context),
      "数/符")
    XCTAssertEqual(
      KeyboardAction.clipboardHistory.standardButtonText(for: context),
      "历史")
    let appearance = StandardKeyboardAppearance(keyboardContext: context)
    XCTAssertEqual(appearance.buttonFontSize(for: .clipboardHistory), 13)

    // 非液态玻璃九键底行第一键仍显示 123。
    let plain = makeContext(liquidGlass: false)
    XCTAssertEqual(
      KeyboardAction.keyboardType(.numericNineGrid).standardButtonText(for: plain),
      "123")
  }

  func testUpsertOrderDedupeAndPromote() {
    let store = ClipboardHistoryStore(storeURL: nil)
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    XCTAssertTrue(store.upsert("第一条", now: t0))
    XCTAssertTrue(store.upsert("第二条", now: t0.addingTimeInterval(1)))
    XCTAssertEqual(store.items.map(\.text), ["第二条", "第一条"])

    // 重复复制同一内容不新增行，置顶且 id 不变。
    let firstID = store.items[1].id
    XCTAssertTrue(store.upsert("第一条", now: t0.addingTimeInterval(2)))
    XCTAssertEqual(store.items.map(\.text), ["第一条", "第二条"])
    XCTAssertEqual(store.items[0].id, firstID)

    // 点选置顶同理。
    store.promote("第二条", now: t0.addingTimeInterval(3))
    XCTAssertEqual(store.items.map(\.text), ["第二条", "第一条"])
  }

  func testRejectsWhitespaceAndOverlong() {
    let store = ClipboardHistoryStore(storeURL: nil)
    XCTAssertFalse(store.upsert("   \n\t "))
    XCTAssertFalse(store.upsert(String(repeating: "字", count: ClipboardHistoryStore.maxCharacters + 1)))
    XCTAssertTrue(store.items.isEmpty)
    XCTAssertTrue(store.upsert(String(repeating: "字", count: ClipboardHistoryStore.maxCharacters)))
  }

  func testCapAtFiftyEvictsOldest() {
    let store = ClipboardHistoryStore(storeURL: nil)
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    for index in 0..<55 {
      store.upsert("条目\(index)", now: t0.addingTimeInterval(TimeInterval(index)))
    }
    XCTAssertEqual(store.items.count, 50)
    XCTAssertEqual(store.items.first?.text, "条目54")
    XCTAssertEqual(store.items.last?.text, "条目5")
  }

  func testPersistenceRoundtripAndDeleteRemovesFileWhenEmpty() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("clipboard_history.json")

    let store = ClipboardHistoryStore(storeURL: url)
    store.upsert("甲")
    store.upsert("乙")
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

    let reloaded = ClipboardHistoryStore(storeURL: url)
    XCTAssertEqual(reloaded.items.map(\.text), ["乙", "甲"])

    let removed = reloaded.delete(id: reloaded.items[0].id)
    XCTAssertEqual(removed?.text, "乙")
    XCTAssertEqual(ClipboardHistoryStore(storeURL: url).items.map(\.text), ["甲"])

    // 删到空：存储文件本身删除，不留痕迹。
    reloaded.delete(id: reloaded.items[0].id)
    XCTAssertTrue(reloaded.items.isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
  }
}
