//
//  NineGridSwipeTest.swift
//
//  九宫格上滑数字去除（3.2.15）：Resources/SharedSupport/hamster.yaml
//  原先在「中文九宫格滑动设置」里给每个字母键配了 up → character(数字)
//  的划动（ABC 上滑出 2、TUV 上滑出 8……），皇上令摘除。本测试在
//  布局定义层验证：用与生产相同的 YAMLDecoder 把出货 hamster.yaml
//  解成 HamsterConfiguration，断言 chineseNineGrid 的划动映射里
//  不再有任何 up 方向；同时以「其他键盘仍存在 up 划动」作对照，
//  证明解析有效、且没有误伤 26 键等其他布局的划动配置。
//  数据经 HAMSTER_KEYBOARD_RESOURCES_DIR 指向 Resources/SharedSupport
//  （与出货 IPA 同源）；本地未设置时跳过，CI 里跳过视为失败（见校验步）。
//

import Foundation
import XCTest
import Yams

@testable import HamsterKeyboardKit
import HamsterKit

final class NineGridSwipeTest: XCTestCase {
  func testNineGridHasNoSwipeUpActions() throws {
    let env = ProcessInfo.processInfo.environment["HAMSTER_KEYBOARD_RESOURCES_DIR"]
    try XCTSkipUnless(env != nil && !(env!.isEmpty),
                      "HAMSTER_KEYBOARD_RESOURCES_DIR not set; nine-grid swipe test skipped")
    let yamlURL = URL(fileURLWithPath: env!).appendingPathComponent("hamster.yaml")
    let data = try Data(contentsOf: yamlURL)
    let configuration = try YAMLDecoder().decode(HamsterConfiguration.self, from: data)

    let mapping = configuration.swipe?.keyboardSwipeMapping ?? [:]
    XCTAssertFalse(mapping.isEmpty, "swipe mapping empty; hamster.yaml parse suspect")

    // 对照：至少一种其他键盘仍配有 up 划动（26 键的上滑符号等），证明解析有效、其他布局未被误伤
    let otherUpCount = mapping
      .filter { $0.key != .chineseNineGrid }
      .values.flatMap { $0.values }.flatMap { $0 }
      .filter { $0.direction == .up }.count
    XCTAssertGreaterThan(otherUpCount, 0, "no swipe-up actions anywhere; parse suspect or over-deletion")

    // 本体断言：九宫格不得再有任何 up 方向划动（原先是每键一个数字）
    let nineGridSwipes = (mapping[.chineseNineGrid] ?? [:]).values.flatMap { $0 }
    let nineGridUp = nineGridSwipes.filter { $0.direction == .up }
    XCTAssertTrue(nineGridUp.isEmpty,
                  "chineseNineGrid still has swipe-up actions: \(nineGridUp.map { "\($0.action)" })")
  }

  // 3.2.63：九宫格（中文/数字）与英文键盘划动彻底关，配置层剔除这三类
  // 条目（旧用户配置/备份带回的也不生效），中文 26 键条目原样保留；
  // 派生映射 keyboardSwipeMapping 必须同步重建。
  func testRemoveSwipeDisabledKeyboardTypesKeepsOnlyChinese() {
    func swipeKeys(_ digit: String) -> [Key] {
      [Key(action: .character("a"),
           swipe: [KeySwipe(direction: .up, action: .character(digit), label: .empty)])]
    }
    let chineseKeys = swipeKeys("1")
    var swipe = KeyboardSwipeConfiguration(keyboardSwipe: [
      KeyboardSwipe(keyboardType: .chineseNineGrid, keys: swipeKeys("2")),
      KeyboardSwipe(keyboardType: .numericNineGrid, keys: swipeKeys("3")),
      KeyboardSwipe(keyboardType: .alphabetic(.lowercased), keys: swipeKeys("4")),
      KeyboardSwipe(keyboardType: .alphabetic(.uppercased), keys: swipeKeys("5")),
      KeyboardSwipe(keyboardType: .chinese(.lowercased), keys: chineseKeys),
    ])

    swipe.removeSwipeDisabledKeyboardTypes()

    XCTAssertEqual(swipe.keyboardSwipe?.count, 1)
    XCTAssertEqual(swipe.keyboardSwipe?.first?.keyboardType, .chinese(.lowercased))
    XCTAssertEqual(swipe.keyboardSwipe?.first?.keys, chineseKeys)
    XCTAssertEqual(Set(swipe.keyboardSwipeMapping.keys), [.chinese(.lowercased)])
    XCTAssertEqual(swipe.keyboardSwipeMapping[.chinese(.lowercased)]?[.character("a")]?.first?.action,
                   .character("1"))
  }
}
