//
//  KeyboardLayoutPersistenceTest.swift
//
//  3.2.39: 键盘弹出记住上次缩回时布局的单元测试。
//  覆盖：所有 KeyboardType 编码/解码往返、未知/损坏值拒绝、App Group
//  UserDefaults 存取、恢复时覆盖配置默认并发布 keyboardTypePublished、
//  首次安装无记录保持默认中文九宫格、豆包分支不碰、恢复后候选栏约束重算。
//

import Combine
import Foundation
import HamsterKit
import UIKit
import XCTest

@testable import HamsterKeyboardKit

final class KeyboardLayoutPersistenceTest: XCTestCase {
  private func makeDefaults() -> UserDefaults {
    let suite = "KeyboardLayoutPersistenceTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return defaults
  }

  private func makeLiquidGlassConfiguration(
    useKeyboardType: String?,
    doubaoStyle: Bool
  ) -> HamsterConfiguration {
    let keyboard = KeyboardConfiguration(
      useKeyboardType: useKeyboardType,
      liquidGlassStyle: true,
      doubaoStyle: doubaoStyle)
    let toolbar = KeyboardToolbarConfiguration(
      enableToolbar: true,
      heightOfToolbar: 40,
      heightOfCodingArea: 15,
      swipePaging: true)
    return HamsterConfiguration(toolbar: toolbar, keyboard: keyboard)
  }

  // MARK: - 编码 / 解码

  func testEncodeDecodeRoundTripsAllLayouts() {
    let types: [KeyboardType] = [
      .chineseNineGrid,
      .alphabetic(.lowercased),
      .alphabetic(.uppercased),
      .chinese(.lowercased),
      .chinese(.uppercased),
      .custom(named: "my:keyboard", case: .lowercased),
      .numeric,
      .symbolic,
      .email,
      .emojis,
      .images,
      .chineseNumeric,
      .chineseSymbolic,
      .numericNineGrid,
      .classifySymbolic,
      .classifySymbolicOfLight,
    ]
    for type in types {
      let encoded: String = KeyboardLayoutPersistence.encode(type)
      XCTAssertEqual(KeyboardLayoutPersistence.decode(encoded), type, "round trip failed for \(encoded)")
    }
  }

  func testDecodeRejectsUnknownAndMalformedValues() {
    XCTAssertNil(KeyboardLayoutPersistence.decode(""))
    XCTAssertNil(KeyboardLayoutPersistence.decode("unknown"))
    XCTAssertNil(KeyboardLayoutPersistence.decode("alphabetic:bad"))
    XCTAssertNil(KeyboardLayoutPersistence.decode("chinese:bad"))
    XCTAssertNil(KeyboardLayoutPersistence.decode("custom:lowercased:"))
    XCTAssertNil(KeyboardLayoutPersistence.decode("custom:bad:name"))
  }

  func testSaveAndLoadFromInjectedDefaults() {
    let defaults = makeDefaults()
    XCTAssertNil(KeyboardLayoutPersistence.load(from: defaults))

    KeyboardLayoutPersistence.save(.alphabetic(.lowercased), to: defaults)
    XCTAssertEqual(KeyboardLayoutPersistence.load(from: defaults), .alphabetic(.lowercased))

    KeyboardLayoutPersistence.save(.chineseNineGrid, to: defaults)
    XCTAssertEqual(KeyboardLayoutPersistence.load(from: defaults), .chineseNineGrid)

    KeyboardLayoutPersistence.save(.chinese(.lowercased), to: defaults)
    XCTAssertEqual(KeyboardLayoutPersistence.load(from: defaults), .chinese(.lowercased))
  }

  // MARK: - 恢复 / 首次安装 / 豆包不碰

  func testRestoreUsesSavedLayoutOverConfigurationAndPublishes() {
    let defaults = makeDefaults()
    KeyboardLayoutPersistence.save(.alphabetic(.lowercased), to: defaults)

    let context = KeyboardContext()
    context.hamsterConfiguration = makeLiquidGlassConfiguration(
      useKeyboardType: "chineseNineGrid", doubaoStyle: false)
    context.setKeyboardType(.chineseNineGrid)

    var received: [KeyboardType] = []
    let token = context.keyboardTypePublished.sink { received.append($0) }
    context.restoreLastKeyboardTypeIfNeeded(defaults: defaults)
    token.cancel()

    XCTAssertEqual(context.keyboardType, .alphabetic(.lowercased))
    XCTAssertEqual(received, [.alphabetic(.lowercased)])

    // 配置改判不能把刚恢复的布局覆盖回默认。
    context.refreshInitialKeyboardTypeFromConfiguration()
    XCTAssertEqual(context.keyboardType, .alphabetic(.lowercased))
  }

  func testRestoreWithoutSavedRecordKeepsDefault() {
    let defaults = makeDefaults()
    let context = KeyboardContext()
    context.hamsterConfiguration = makeLiquidGlassConfiguration(
      useKeyboardType: "chineseNineGrid", doubaoStyle: false)
    context.setKeyboardType(.chineseNineGrid)

    var received: [KeyboardType] = []
    let token = context.keyboardTypePublished.sink { received.append($0) }
    context.restoreLastKeyboardTypeIfNeeded(defaults: defaults)
    token.cancel()

    XCTAssertEqual(context.keyboardType, .chineseNineGrid)
    XCTAssertTrue(received.isEmpty)
    XCTAssertNil(KeyboardLayoutPersistence.load(from: defaults))
  }

  func testFirstInstallDefaultSelectKeyboardIsChineseNineGrid() {
    let context = KeyboardContext()
    context.hamsterConfiguration = makeLiquidGlassConfiguration(
      useKeyboardType: nil, doubaoStyle: false)
    XCTAssertEqual(context.selectKeyboard, .chineseNineGrid)
  }

  func testDoubaoBranchDoesNotRestoreOrOverwriteSavedLayout() {
    let defaults = makeDefaults()
    KeyboardLayoutPersistence.save(.alphabetic(.lowercased), to: defaults)

    let context = KeyboardContext()
    context.hamsterConfiguration = makeLiquidGlassConfiguration(
      useKeyboardType: "chineseNineGrid", doubaoStyle: true)
    context.setKeyboardType(.chineseNineGrid)

    context.restoreLastKeyboardTypeIfNeeded(defaults: defaults)
    XCTAssertEqual(context.keyboardType, .chineseNineGrid)

    context.saveLastKeyboardTypeIfNeeded(defaults: defaults)
    XCTAssertEqual(KeyboardLayoutPersistence.load(from: defaults), .alphabetic(.lowercased))
  }

  // MARK: - 恢复后候选栏约束重算（任务4教训）

  func testRestoreRefreshesCandidateBarConstraintsFromChineseNineGridToEnglish() {
    let defaults = makeDefaults()
    KeyboardLayoutPersistence.save(.alphabetic(.lowercased), to: defaults)

    let context = KeyboardContext()
    context.hamsterConfiguration = makeLiquidGlassConfiguration(
      useKeyboardType: "chineseNineGrid", doubaoStyle: false)
    context.deviceType = .phone
    context.interfaceOrientation = .portrait
    context.screenSize = CGSize(width: 440, height: 956)
    context.setKeyboardType(.chineseNineGrid)
    XCTAssertTrue(context.isLiquidGlassEnabled)

    let style = StandardKeyboardAppearance(keyboardContext: context).candidateBarStyle
    let bar = CandidateBarView(
      style: style,
      actionHandler: LayoutPersistenceStubActionHandler(),
      keyboardContext: context,
      rimeContext: RimeContext())
    bar.frame = CGRect(x: 0, y: 0, width: 440, height: context.heightOfToolbar)
    bar.layoutIfNeeded()
    XCTAssertEqual(bar.phoneticLabel.frame.height, context.heightOfCodingArea, accuracy: 0.5)

    let switched = expectation(description: "bar relayouts after restoring layout")
    let token = context.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { _ in switched.fulfill() }
    context.restoreLastKeyboardTypeIfNeeded(defaults: defaults)
    wait(for: [switched], timeout: 1)
    token.cancel()
    bar.setNeedsLayout()
    bar.layoutIfNeeded()

    XCTAssertEqual(context.keyboardType, .alphabetic(.lowercased))
    XCTAssertEqual(bar.phoneticLabel.frame.height, 0, accuracy: 0.5)
    XCTAssertEqual(bar.candidatesArea.frame.minY, 0, accuracy: 0.5)
    XCTAssertEqual(bar.candidatesArea.frame.height, context.heightOfToolbar, accuracy: 0.5)
  }
}

private final class LayoutPersistenceStubActionHandler: KeyboardActionHandler {
  func canHandle(_ gesture: KeyboardGesture, on action: KeyboardAction) -> Bool { false }
  func handle(_ action: KeyboardAction) {}
  func handle(_ gesture: KeyboardGesture, on action: KeyboardAction) {}
  func handle(_ gesture: KeyboardGesture, on key: Key) {}
  func handleDrag(on action: KeyboardAction, from startLocation: CGPoint, to currentLocation: CGPoint) {}
}
