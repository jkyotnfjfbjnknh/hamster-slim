//
//  PasteboardHintTest.swift
//
//  3.2.37: 粘贴板提示（预测栏展示前四字、点选上屏、只在新复制时提示）单元测试。
//  3.2.38: 读不到文本/空内容不记 changeCount，下次弹出重试展示；成功展示后才记。
//  覆盖：前四字符截取（中文/英文/数字/不足四字/正好四字/含换行）、
//  changeCount 首次安装不展示、未变不读不展示、变了展示、展示后同计数不再展示、
//  无完全访问静默不展示、空内容不展示、读不到文本重试展示、重新复制再提示、
//  点选全文上屏、打字让位。
//

import Foundation
import HamsterKit
import UIKit
import XCTest

@testable import HamsterKeyboardKit

final class PasteboardHintTest: XCTestCase {
  private func makeDefaults() -> (UserDefaults, String) {
    let suite = "PasteboardHintTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return (defaults, suite)
  }

  // MARK: - 前四字符截取

  func testPreviewChinese() {
    XCTAssertEqual(PasteboardHintStore.previewText(from: "你好世界"), "你好世界")
    XCTAssertEqual(PasteboardHintStore.previewText(from: "你好世界啊"), "你好世界...")
    XCTAssertEqual(PasteboardHintStore.previewText(from: "你好"), "你好")
  }

  func testPreviewEnglish() {
    XCTAssertEqual(PasteboardHintStore.previewText(from: "abcd"), "abcd")
    XCTAssertEqual(PasteboardHintStore.previewText(from: "abcde"), "abcd...")
    XCTAssertEqual(PasteboardHintStore.previewText(from: "ab"), "ab")
  }

  func testPreviewDigits() {
    XCTAssertEqual(PasteboardHintStore.previewText(from: "1234"), "1234")
    XCTAssertEqual(PasteboardHintStore.previewText(from: "12345"), "1234...")
    XCTAssertEqual(PasteboardHintStore.previewText(from: "12"), "12")
  }

  func testPreviewNewlineAndEmpty() {
    // 换行按一个 Character 计。
    XCTAssertEqual(PasteboardHintStore.previewText(from: "a\nbcd"), "a\nbc...")
    XCTAssertEqual(PasteboardHintStore.previewText(from: "ab\nc"), "ab\nc")
    XCTAssertNil(PasteboardHintStore.previewText(from: ""))
  }

  // MARK: - changeCount 新旧判定

  func testFirstAppearanceRecordsCountWithoutShowing() {
    let (defaults, _) = makeDefaults()
    let store = PasteboardHintStore(defaults: defaults)
    var didRead = false
    let shown = store.refreshForKeyboardAppearance(changeCount: 10, hasFullAccess: true) {
      didRead = true
      return "不应被读取"
    }
    XCTAssertFalse(shown)
    XCTAssertFalse(didRead, "首次安装无记录时不应读粘贴板内容")
    XCTAssertNil(store.hintCandidate)
    XCTAssertEqual(defaults.integer(forKey: PasteboardHintStore.lastChangeCountKey), 10)
  }

  func testUnchangedChangeCountDoesNotShowOrRead() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    var didRead = false
    let shown = store.refreshForKeyboardAppearance(changeCount: 10, hasFullAccess: true) {
      didRead = true
      return "旧内容"
    }
    XCTAssertFalse(shown)
    XCTAssertFalse(didRead, "changeCount 未变不应读内容")
    XCTAssertNil(store.hintCandidate)
  }

  func testChangedChangeCountShowsPreviewAndKeepsFullTextInMemory() throws {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    let shown = store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: true) {
      "你好世界啊"
    }
    XCTAssertTrue(shown)
    let candidate = try XCTUnwrap(store.hintCandidate)
    XCTAssertEqual(candidate.title, "你好世界...")
    XCTAssertEqual(candidate.text, "你好世界啊")
    XCTAssertTrue(candidate.isPasteboardHint)
    XCTAssertEqual(store.fullText, "你好世界啊")
    // 只持久化 changeCount，不持久化内容。
    XCTAssertEqual(defaults.integer(forKey: PasteboardHintStore.lastChangeCountKey), 11)
    XCTAssertFalse(String(describing: defaults.dictionaryRepresentation()).contains("你好世界"))
  }

  func testShownCountIsNotShownAgainOnNextAppearance() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    XCTAssertTrue(store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: true) { "hello world" })

    // 下次弹出：同计数不展示、不读内容。
    var didRead = false
    let shownAgain = store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: true) {
      didRead = true
      return "hello world"
    }
    XCTAssertFalse(shownAgain)
    XCTAssertFalse(didRead)
    XCTAssertNil(store.hintCandidate)
    XCTAssertNil(store.fullText)
  }

  func testNewCopyWithSameContentShowsAgain() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    XCTAssertTrue(store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: true) { "abcd" })
    store.dismissHint()
    // 重新复制同一内容，changeCount 变了 → 再提示。
    XCTAssertTrue(store.refreshForKeyboardAppearance(changeCount: 12, hasFullAccess: true) { "abcd" })
    XCTAssertEqual(store.hintCandidate?.title, "abcd")
  }

  func testNoFullAccessDoesNotReadOrShow() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    var didRead = false
    let shown = store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: false) {
      didRead = true
      return "秘密"
    }
    XCTAssertFalse(shown)
    XCTAssertFalse(didRead, "无完全访问时不应读粘贴板")
    XCTAssertNil(store.hintCandidate)
  }

  func testEmptyTextDoesNotShow() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    let emptyShown: Bool = store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: true) { "" }
    XCTAssertFalse(emptyShown)
    let nilShown: Bool = store.refreshForKeyboardAppearance(changeCount: 12, hasFullAccess: true) { nil }
    XCTAssertFalse(nilShown)
    XCTAssertNil(store.hintCandidate)
    XCTAssertNil(store.fullText)
    // 内容为空/读不到文本时都不记 changeCount。
    let storedCount: Int? = defaults.object(forKey: PasteboardHintStore.lastChangeCountKey) as? Int
    XCTAssertEqual(storedCount, 10)
  }

  func testUnreadableTextDoesNotRecordCountAndRetriesNextAppearance() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)

    // 第一次弹出：读取被系统确认框打断/用户拒绝，读不到文本。
    let readNil: () -> String? = { return nil }
    let firstShown: Bool = store.refreshForKeyboardAppearance(
      changeCount: 11,
      hasFullAccess: true,
      readText: readNil
    )
    XCTAssertFalse(firstShown)
    XCTAssertNil(store.hintCandidate)
    XCTAssertNil(store.fullText)
    let countAfterFailure: Int? = defaults.object(forKey: PasteboardHintStore.lastChangeCountKey) as? Int
    XCTAssertEqual(countAfterFailure, 10, "读不到文本时不应记 changeCount")

    // 下次键盘弹出：同一 changeCount 重试读取，成功读到文本才展示并记计数。
    let readText: () -> String? = { return "重试成功" }
    let retryShown: Bool = store.refreshForKeyboardAppearance(
      changeCount: 11,
      hasFullAccess: true,
      readText: readText
    )
    XCTAssertTrue(retryShown)
    XCTAssertEqual(store.hintCandidate?.title, "重试成功")
    XCTAssertEqual(store.fullText, "重试成功")
    let countAfterShow: Int? = defaults.object(forKey: PasteboardHintStore.lastChangeCountKey) as? Int
    XCTAssertEqual(countAfterShow, 11, "成功展示后才记 changeCount")
  }

  // MARK: - 点选上屏与让位

  func testSelectHintInsertsFullTextThenDismisses() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    XCTAssertTrue(store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: true) {
      "你好世界啊，很长的一段粘贴内容"
    })
    let proxy = FakeTextDocumentProxy()
    store.selectHint(into: proxy)
    XCTAssertEqual(proxy.text, "你好世界啊，很长的一段粘贴内容")
    XCTAssertNil(store.hintCandidate)
    XCTAssertNil(store.fullText)
  }

  func testDismissOnTypingHidesHintWithinSameAppearance() {
    let (defaults, _) = makeDefaults()
    defaults.set(10, forKey: PasteboardHintStore.lastChangeCountKey)
    let store = PasteboardHintStore(defaults: defaults)
    XCTAssertTrue(store.refreshForKeyboardAppearance(changeCount: 11, hasFullAccess: true) { "hello world" })
    store.dismissHint()
    XCTAssertNil(store.hintCandidate)
    XCTAssertNil(store.fullText)
    // 让位后不读内容，也不会因为 dismiss 再次出现。
    store.dismissHint()
    XCTAssertNil(store.hintCandidate)
  }
}
