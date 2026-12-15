//
//  KeyboardLayoutConfiguration.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2021-10-01.
//  Copyright © 2021-2023 Daniel Saidi. All rights reserved.
//

import Foundation
import UIKit

/**
 This type defines layout configurations for various devices,
 given the current screen size and orientation.

 该类型根据当前屏幕尺寸和方向，为各种设备定义布局配置。

 The standard, parameterless configuration can be changed to
 affect the global defaults.

 可以更改无参数的标准配置，以影响全局默认值。
 */
public struct KeyboardLayoutConfiguration: Equatable
{
  /**
   The corner radius of a keyboard button in the keyboard.

   键盘中按键的圆角半径。
   */
  public var buttonCornerRadius: CGFloat

  /**
   The edge insets of a keyboard button in the keyboard.

   键盘中按键的边缘嵌入。
   */
  public var buttonInsets: UIEdgeInsets

  /**
   The total height incl. insets, of a row in the keyboard.

   键盘中单行的总高度（包括嵌入部分）。
   */
  public var rowHeight: CGFloat

  /**
    Create a new layout configuration.

    创建新的布局配置。

    - Parameters:
      - buttonCornerRadius: The corner radius of a keyboard button in the keyboard.
      - buttonInsets: The edge insets of a keyboard button in the keyboard.
      - rowHeight: The total height incl. insets, of a row in the keyboard.
   */
  public init(
    buttonCornerRadius: CGFloat,
    buttonInsets: UIEdgeInsets,
    rowHeight: CGFloat)
  {
    self.buttonCornerRadius = buttonCornerRadius
    self.buttonInsets = buttonInsets
    self.rowHeight = rowHeight
  }
}

public extension KeyboardLayoutConfiguration
{
  /**
   The standard config for the provided `context`.

   根据提供的 `context` 的生成标准配置。
   */
  static func standard(
    for context: KeyboardContext
  ) -> KeyboardLayoutConfiguration
  {
    var config = unscaledStandard(for: context)
    // 键盘高度调节（设置里的滑杆，0.8–1.3）：只放大/缩小行高，按键内边距不变，横竖屏都生效。
    let scale = context.keyboardHeightScale
    if abs(scale - 1) > 0.001 {
      config.rowHeight = (config.rowHeight * scale * 2).rounded() / 2
    }
    return config
  }

  /// 不含高度调节的标准配置。
  static func unscaledStandard(
    for context: KeyboardContext
  ) -> KeyboardLayoutConfiguration
  {
    // 豆包风格：iPhone 非浮动时用按豆包截图量出的几何（见 doubaoPhone / doubaoPhoneLandscape）。
    if context.isDoubaoStyleEnabled, !context.isKeyboardFloating, context.deviceType == .phone {
      return context.interfaceOrientation.isPortrait ? .doubaoPhone(width: context.doubaoPortraitWidth) : .doubaoPhoneLandscape
    }
    // 液态玻璃（iOS 26 样式）：大屏 iPhone 竖屏（16 Pro Max 是 440×956，原判断只认 428×926）
    // 用 Pro Max 行高 56 / 按键高 45，和系统键盘真机截图一致。
    if context.isLiquidGlassEnabled, !context.isKeyboardFloating, context.deviceType == .phone,
       context.interfaceOrientation.isPortrait, min(context.screenSize.width, context.screenSize.height) >= 428
    {
      // 工具栏 47→57(+10) 与四行行高 56→53(−12) 合计总高 −2，与系统九键齐平；
      // 键高靠竖直内边距 5.5→4.5 保 44pt。只改这条液态玻璃竖屏路径，不动全局默认值。
      var config = KeyboardLayoutConfiguration.standardPhoneProMax
      config.rowHeight = Self.liquidGlassPhoneProMaxRowHeight
      config.buttonInsets = Self.liquidGlassPhoneProMaxButtonInsets
      return config
    }
    return standard(
      forDevice: context.isKeyboardFloating ? .phone : context.deviceType,
      screenSize: context.screenSize,
      orientation: context.interfaceOrientation)
  }

  /**
   The standard config for the provided device and screen.

   尴所提供设备和屏幕参数, 生成标准配置。
   */
  static func standard(
    forDevice device: DeviceType,
    screenSize size: CGSize,
    orientation: InterfaceOrientation) -> KeyboardLayoutConfiguration
  {
    switch device
    {
    case .pad: return standardPad(forScreenSize: size, orientation: orientation)
    default: return standardPhone(forScreenSize: size, orientation: orientation)
    }
  }

  /**
   The standard pad config for the provided `screen`.

   根据所提供 `screen`，生成标准 pad 配置。
   */
  static func standardPad(
    forScreenSize size: CGSize,
    orientation: InterfaceOrientation) -> KeyboardLayoutConfiguration
  {
    let isPortrait = orientation.isPortrait
    if size.isScreenSize(.iPadProLargeScreenPortrait)
    {
      return isPortrait ? .standardPadProLarge : .standardPadProLargeLandscape
    }
    return isPortrait ? .standardPad : .standardPadLandscape
  }

  /**
   The standard phone config for the provided `screen`.

   根据所提供 `screen`，生成标准 phone 配置。
   */
  static func standardPhone(
    forScreenSize size: CGSize,
    orientation: InterfaceOrientation) -> KeyboardLayoutConfiguration
  {
    let isPortrait = orientation.isPortrait
    if size.isEqual(to: .iPhoneProMaxScreenPortrait, withTolerance: 10)
    {
      return isPortrait ? .standardPhoneProMax : .standardPhoneProMaxLandscape
    }
    return isPortrait ? .standardPhone : .standardPhoneLandscape
  }

  /**
   The standard config for an iPad in portait.

   iPad 纵向的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPad = KeyboardLayoutConfiguration(
    buttonCornerRadius: 5,
    buttonInsets: .horizontal(6, vertical: 4),
    rowHeight: standardPadRowHeight)

  /**
   The standard iPad portait row height.

   标准 iPad 纵向行高。
   */
  static let standardPadRowHeight = 64.0

  /**
   The standard config for an iPad in landscape.

   横向 iPad 的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPadLandscape = KeyboardLayoutConfiguration(
    buttonCornerRadius: 7,
    buttonInsets: .horizontal(7, vertical: 6),
    rowHeight: standardPadLandscapeRowHeight)

  /**
   The standard iPad landscape row height.

   标准 iPad 横向行高度。
   */
  static let standardPadLandscapeRowHeight = 86.0

  /**
   The standard config for a large iPad Pro in portrait.

   大型 iPad Pro 纵向的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPadProLarge = KeyboardLayoutConfiguration(
    buttonCornerRadius: 6,
    buttonInsets: .horizontal(4, vertical: 4),
    rowHeight: standardPadProLargeRowHeight)

  /**
   The standard large iPad Pro portrait row height.

   标准大尺寸 iPad Pro 纵向行高度。
   */
  static let standardPadProLargeRowHeight = 69.0

  /**
   The standard config for a large iPad Pro in landscape.

   大型 iPad Pro 横向的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPadProLargeLandscape = KeyboardLayoutConfiguration(
    buttonCornerRadius: 8,
    buttonInsets: .horizontal(7, vertical: 5),
    rowHeight: standardPadProLargeLandscapeRowHeight)

  /**
   The standard large iPad Pro landscape row height.

   标准大尺寸 iPad Pro 横向行高度。
   */
  static let standardPadProLargeLandscapeRowHeight = 88.0

  /**
   The standard config for an iPhone in portrait.

   纵向 iPhone 的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPhone = KeyboardLayoutConfiguration(
    buttonCornerRadius: 5,
    buttonInsets: .horizontal(3, vertical: 6),
    rowHeight: standardPhoneRowHeight)

  /**
   The standard iPhone portrait row height.

   标准的 iPhone 纵向行高。
   */
  static var standardPhoneRowHeight = 54.0

  /**
   The standard config for an iPhone in landscape.

   横向 iPhone 的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPhoneLandscape = KeyboardLayoutConfiguration(
    buttonCornerRadius: 5,
    buttonInsets: .horizontal(3, vertical: 4),
    rowHeight: standardPhoneLandscapeRowHeight)

  /**
   The standard iPhone landscape row height.

   标准的 iPhone 横向行高。
   */
  static var standardPhoneLandscapeRowHeight = 40.0

  /**
   The standard config for an iPhone Pro Max in portrait.

   纵向 iPhone Pro Max 的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPhoneProMax = KeyboardLayoutConfiguration(
    buttonCornerRadius: 5,
    buttonInsets: .horizontal(3, vertical: 5.5),
    rowHeight: standardPhoneProMaxRowHeight)

  /**
   The standard iPhone Pro Max portrait row height.

   标准 iPhone Pro Max 纵向行高
   */
  static var standardPhoneProMaxRowHeight = 56.0

  /// 液态玻璃竖屏 iPhone Pro Max 行高：56 → 53，四行让出 12pt，与工具栏 +10 组成总高 −2。
  static var liquidGlassPhoneProMaxRowHeight = 53.0

  /// 液态玻璃竖屏 iPhone Pro Max 按键内边距：竖直 5.5 → 4.5，键高 = 53 − 9 = 44pt。
  static var liquidGlassPhoneProMaxButtonInsets = UIEdgeInsets(top: 4.5, left: 3, bottom: 4.5, right: 3)

  /**
   The standard config for an iPhone Pro Max in landscape.

   横向 iPhone Pro Max 的标准配置。

   You can change this value to affect the global default.

   您可以更改该值以影响全局默认值。
   */
  static var standardPhoneProMaxLandscape = KeyboardLayoutConfiguration(
    buttonCornerRadius: 5,
    buttonInsets: .horizontal(3, vertical: 4),
    rowHeight: standardPhoneProMaxLandscapeRowHeight)

  /**
   The standard iPhone Pro Max Landscape row height.

   标准 iPhone Pro Max 横向行高。
   */
  static var standardPhoneProMaxLandscapeRowHeight = 40.0

  /**
   豆包风格 iPhone 竖屏：r3 按 iPhone 16 Pro Max 真机截图按屏宽等比量得（见 DoubaoMetrics）。
   440pt：行高 56.5、键高 45.25（上内边距 7.75、下 3.5）、横向内边距 2.875、圆角 8.5。
   */
  static func doubaoPhone(width: CGFloat) -> KeyboardLayoutConfiguration {
    KeyboardLayoutConfiguration(
      buttonCornerRadius: DoubaoMetrics.cornerRadius(width: width),
      buttonInsets: UIEdgeInsets(
        top: DoubaoMetrics.insetTop(width: width),
        left: DoubaoMetrics.horizontalInset(width: width),
        bottom: DoubaoMetrics.insetBottom(width: width),
        right: DoubaoMetrics.horizontalInset(width: width)),
      rowHeight: DoubaoMetrics.rowHeight(width: width))
  }

  /// 豆包风格 iPhone 横屏（无横屏参考图，按竖屏比例收窄，估值）。
  static var doubaoPhoneLandscape = KeyboardLayoutConfiguration(
    buttonCornerRadius: 6,
    buttonInsets: .horizontal(3, vertical: 3.5),
    rowHeight: 41)
}
