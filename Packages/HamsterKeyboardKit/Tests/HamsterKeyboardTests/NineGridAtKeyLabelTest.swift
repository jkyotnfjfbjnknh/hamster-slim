//
//  NineGridAtKeyLabelTest.swift
//
//  九键左上角键改标（3.2.64）：内部 symbol 仍是 "@#"，但液态玻璃下
//  点按只上屏 @、组字中作拼音分隔符，输不了 #。空闲键面只显示「@」，
//  组字中显示「分隔」，组字结束变回「@」；其余九键字母键不变。
//

import XCTest

@testable import HamsterKeyboardKit

final class NineGridAtKeyLabelTest: XCTestCase {
  func testAtKeyStandardButtonTextDropsHash() {
    let context = KeyboardContext()
    XCTAssertEqual(KeyboardAction.chineseNineGrid(Symbol(char: "@#")).standardButtonText(for: context), "@")
  }

  func testOtherNineGridKeysUnchanged() {
    let context = KeyboardContext()
    for letters in ["ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"] {
      XCTAssertEqual(KeyboardAction.chineseNineGrid(Symbol(char: letters)).standardButtonText(for: context), letters)
    }
  }

  func testAtKeyLabelFollowsComposingState() {
    let atKey = KeyboardAction.chineseNineGrid(Symbol(char: "@#"))
    XCTAssertTrue(atKey.isChineseNineGridAtKey)
    XCTAssertEqual(atKey.chineseNineGridAtKeyLabel(isComposing: false), "@")
    XCTAssertEqual(atKey.chineseNineGridAtKeyLabel(isComposing: true), "分隔")

    let letterKey = KeyboardAction.chineseNineGrid(Symbol(char: "ABC"))
    XCTAssertFalse(letterKey.isChineseNineGridAtKey)
    XCTAssertNil(letterKey.chineseNineGridAtKeyLabel(isComposing: false))
    XCTAssertNil(letterKey.chineseNineGridAtKeyLabel(isComposing: true))
  }
}
