//
//  NineGridGlobeKeyTest.swift
//
//  液态玻璃风格九宫格底行空格右侧的地球键（切英文），以及 26 键英文
//  底行对称位置的中英切换键（切回主键盘）。本机无 Xcode，留待 CI 的
//  iOS 26.2 模拟器验证。
//

import Foundation
import XCTest

@testable import HamsterKeyboardKit

final class NineGridGlobeKeyTest: XCTestCase {
  private func makeContext(
    liquidGlass: Bool,
    doubaoStyle: Bool = false,
    chineseEnglishSwitchButtonIsOnLeftOfSpaceButton: Bool = false,
    orientation: InterfaceOrientation = .portrait
  ) -> KeyboardContext {
    let keyboard = KeyboardConfiguration(
      useKeyboardType: "chineseNineGrid",
      displayClassifySymbolButton: false,
      displayChineseEnglishSwitchButton: true,
      chineseEnglishSwitchButtonIsOnLeftOfSpaceButton: chineseEnglishSwitchButtonIsOnLeftOfSpaceButton,
      enableNineGridOfNumericKeyboard: true,
      liquidGlassStyle: liquidGlass,
      doubaoStyle: doubaoStyle)
    let context = KeyboardContext()
    context.hamsterConfiguration = HamsterConfiguration(keyboard: keyboard)
    context.deviceType = .phone
    context.interfaceOrientation = orientation
    context.screenSize = CGSize(width: 440, height: 956)
    context.setKeyboardType(.chineseNineGrid)
    return context
  }

  func testLiquidGlassNineGridBottomRowAddsGlobeRightOfSpace() throws {
    let context = makeContext(liquidGlass: true)
    XCTAssertTrue(context.isLiquidGlassEnabled)

    let provider = ChineseNineGridLayoutProvider()
    let rows = provider.actions(context: context)
    XCTAssertEqual(rows.count, 4)

    let bottom = try XCTUnwrap(rows.last)
    // 3.2.66：底行第二键由符号键改为剪贴板历史。
    XCTAssertEqual(bottom, [
      .keyboardType(.numericNineGrid),
      .clipboardHistory,
      .aiPolish,
      .space,
      .keyboardType(.alphabetic(.lowercased)),
    ])
    // 回车仍在第三行末尾（跨两行），不被底行新增键挤走。
    XCTAssertEqual(rows[2].last, .primary(.return))

    let layout = provider.keyboardLayout(for: context)
    XCTAssertEqual(layout.itemRows.last?.map(\.action), bottom)
  }

  func testNonLiquidGlassAndDoubaoKeepThreeKeyBottomRow() throws {
    let plainContext = makeContext(liquidGlass: false)
    XCTAssertFalse(plainContext.isLiquidGlassEnabled)
    let plainBottom = try XCTUnwrap(ChineseNineGridLayoutProvider().actions(context: plainContext).last)
    XCTAssertEqual(plainBottom, [
      .keyboardType(.numericNineGrid),
      .keyboardType(.classifySymbolic),
      .space,
    ])

    // 豆包风格开着时液态玻璃不生效（豆包优先），布局保持原样，不改豆包分支。
    let doubaoContext = makeContext(liquidGlass: true, doubaoStyle: true)
    XCTAssertFalse(doubaoContext.isLiquidGlassEnabled)
    let doubaoBottom = try XCTUnwrap(ChineseNineGridLayoutProvider().actions(context: doubaoContext).last)
    XCTAssertEqual(doubaoBottom, plainBottom)
  }

  func testLiquidGlassNineGridBottomRowWidthsLeaveRoomForSpace() throws {
    let provider = ChineseNineGridLayoutProvider()
    let cases: [(InterfaceOrientation, CGFloat, CGFloat)] = [
      (.portrait, 0.165, 0.28),
      (.landscape, 0.135, 0.34),
    ]
    for (orientation, expectedSmallWidth, expectedSpaceWidth) in cases {
      let context = makeContext(liquidGlass: true, orientation: orientation)
      let small = try XCTUnwrap(provider.smallBottomWidth(for: context).percentageValue)
      let lowerSystem = try XCTUnwrap(provider.lowerSystemButtonWidth(for: context).percentageValue)
      XCTAssertEqual(small, expectedSmallWidth, accuracy: 0.0001)
      XCTAssertEqual(lowerSystem, 0.13, accuracy: 0.0001)

      // 与 ChineseNineGridKeyboard 的约束口径一致：底行固定宽 =
      // 数/符（small）+ 历史（lowerSystem）+ AI（lowerSystem）+ 地球（lowerSystem）
      // + 右列回车（small），空格键不设固定宽、吃掉剩余宽度；合计 1.0，不溢出。
      let fixedWidth = small + lowerSystem * 3 + small
      XCTAssertLessThan(fixedWidth, 1)
      XCTAssertEqual(1 - fixedWidth, expectedSpaceWidth, accuracy: 0.0001)
    }
  }

  func testGlobeActionSwitchesToEnglishAndEnglishBottomRowSwitchesBackToChinese() throws {
    let context = makeContext(liquidGlass: true)
    let provider = ChineseNineGridLayoutProvider()
    let globeAction = try XCTUnwrap(provider.actions(context: context).last?.last)
    XCTAssertEqual(globeAction, .keyboardType(.alphabetic(.lowercased)))

    // 液态玻璃九宫格下该键显示地球图标。
    let appearance = StandardKeyboardAppearance(keyboardContext: context)
    XCTAssertNotNil(appearance.buttonImage(for: globeAction))

    let controller = RecordingKeyboardController()
    globeAction.standardReleaseAction?(controller)
    XCTAssertEqual(controller.recordedKeyboardTypes, [.alphabetic(.lowercased)])

    // 英文 26 键布局：底行为 [123, @, 空格, ., 中, 回车]，切回键在空格右侧，
    // 动作是现有机制 .keyboardType(context.selectKeyboard)，回到主键盘九宫格。
    // 液态玻璃下即便配置写了「切回键在空格左侧」，也固定到右侧与地球键对称。
    for switchOnLeft in [false, true] {
      let englishContext = makeContext(
        liquidGlass: true,
        chineseEnglishSwitchButtonIsOnLeftOfSpaceButton: switchOnLeft)
      englishContext.setKeyboardType(.alphabetic(.lowercased))
      let englishLayout = EnglishKeyboardLayoutProvider().keyboardLayout(for: englishContext)
      let englishBottom = try XCTUnwrap(englishLayout.itemRows.last?.map(\.action))
      XCTAssertEqual(englishBottom, [
        .keyboardType(.numericNineGrid),
        .symbol(.init(char: "@")),
        .space,
        .symbol(.init(char: ".")),
        .keyboardType(.chineseNineGrid),
        .primary(.return),
      ])

      let backAction = englishBottom[4]
      controller.recordedKeyboardTypes.removeAll()
      backAction.standardReleaseAction?(controller)
      XCTAssertEqual(controller.recordedKeyboardTypes, [.chineseNineGrid])
    }
  }
}

private final class RecordingKeyboardController: KeyboardController {
  var recordedKeyboardTypes: [KeyboardType] = []

  func adjustTextPosition(byCharacterOffset offset: Int) {}
  func deleteBackward() {}
  func deleteBackward(times: Int) {}
  func dismissKeyboard() {}
  func insertAutocompleteSuggestion(_ suggestion: AutocompleteSuggestion) {}
  func insertText(_ text: String) {}
  func insertSymbol(_ symbol: Symbol) {}
  func tryHandleShortcutCommand(_ command: ShortcutCommand) {}
  func performAutocomplete() {}
  func performTextContextSync() {}
  func resetAutocomplete() {}
  func selectNextKeyboard() {}
  func selectNextLocale() {}
  func setKeyboardType(_ type: KeyboardType) {
    recordedKeyboardTypes.append(type)
  }

  func setKeyboardCase(_ casing: KeyboardCase) {}
  func openUrl(_ url: URL?) {}
  func resetInputEngine() {}
  func insertRimeKeyCode(_ keyCode: Int32) {}
  func selectSecondaryCandidate() {}
  func returnLastKeyboard() {}
}
