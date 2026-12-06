//
//  NumericNineGridKeyboardLayoutProvider.swift
//
//
//  Created by morse on 2023/9/6.
//

import UIKit

/// 数字九宫格布局 Provider
open class NumericNineGridKeyboardLayoutProvider: KeyboardLayoutProvider {
  static let inputRows: InputSetRows = [
    [InputSetItem("1"), InputSetItem("2"), InputSetItem("3")],
    [InputSetItem("4"), InputSetItem("5"), InputSetItem("6")],
    [InputSetItem("7"), InputSetItem("8"), InputSetItem("9")],
    [InputSetItem("0")],
  ]

  static let insets = UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)

  private let keyboardContext: KeyboardContext

  public var insets: UIEdgeInsets {
    Self.insets
  }

  init(keyboardContext: KeyboardContext) {
    self.keyboardContext = keyboardContext
  }

  /// 豆包风格数字九宫格（r7 以伊森同机真机 IMG_1427 为准）：左列划动符号（% + - *）+ 左下「符号」；
  /// 中间 1-9，最下一行「返回」0「.」；右列 ⌫ / 空格 / @ / 回车（各占一行，不再竖跨两行）。
  public var isDoubaoLayout: Bool {
    keyboardContext.isDoubaoStyleEnabled && keyboardContext.deviceType == .phone && !keyboardContext.isKeyboardFloating
  }

  public func keyboardLayout(for context: KeyboardContext) -> KeyboardLayout {
    let inputs = inputRows(for: context)
    let actions = self.actions(for: inputs, context: context)
    // TODO: 这里添加 swipe 属性
    let items = self.items(for: actions, context: context)
    return KeyboardLayout(itemRows: items)
  }

  public func register(inputSetProvider: InputSetProvider) {
    // TODO: 不需要实现此方法
  }

  open func inputRows(for context: KeyboardContext) -> InputSetRows {
    return Self.inputRows
  }

  open func actions(for rows: InputSetRows, context: KeyboardContext) -> KeyboardActionRows {
    let inputActions = keyboardContext.numberKeyProcessByRimeOnNineGridOfNumericKeyboard
      ? KeyboardActionRows(characters: rows.characters())
      : KeyboardActionRows(symbols: rows.characters())
    var result = KeyboardActionRows()
    result.append(inputActions[0] + topTrailingActions(for: inputActions, context: context))
    result.append(inputActions[1] + middleTrailingActions(for: inputActions, context: context))
    result.append(inputActions[2] + lowerTrailingActions(for: inputActions, context: context))
    result.append(bottomLeadingActions(for: inputActions, context: context) + inputActions[3] + bottomTrailingActions(for: inputActions, context: context))
    return result
  }

  open func items(for actions: KeyboardActionRows, context: KeyboardContext) -> KeyboardLayoutItemRows {
    actions.enumerated().map { row in
      row.element.enumerated().map { action in
        // TODO: 这里添加 swipe 属性
        item(for: action.element, row: row.offset, index: action.offset, context: context)
      }
    }
  }

  open func item(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> KeyboardLayoutItem {
    let size = itemSize(for: action, row: row, index: index, context: context)
    // 与标准键盘同一套边距（纵向 5.5pt、横向 3pt），使九宫格键高 45pt、纵向间距 11pt 与标准键一致
    let insets = itemInsets(for: action, row: row, index: index, context: context)
    let swipes = itemSwipes(for: action, row: row, index: index, context: context)
    return KeyboardLayoutItem(action: action, size: size, insets: insets, swipes: swipes)
  }

  open func itemSize(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> KeyboardLayoutItemSize {
    let width = itemSizeWidth(for: action, row: row, index: index, context: context)
    let height = itemSizeHeight(for: action, row: row, index: index, context: context)
    return KeyboardLayoutItemSize(width: width, height: height)
  }

  open func itemSizeWidth(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> KeyboardLayoutItemWidth {
    switch action {
    case .character: return .input
    default: return .available
    }
  }

  open func itemSizeHeight(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> CGFloat {
    if isDoubaoLayout { return doubaoRowHeight }
    let config = KeyboardLayoutConfiguration.standard(for: context)
    return config.rowHeight
  }

  /// 豆包风格行高：26 键行高 × 55.75 / 56.5（IMG_1427 节距 55.75pt），随键盘高度滑杆一起缩放。
  public var doubaoRowHeight: CGFloat {
    let row = KeyboardLayoutConfiguration.standard(for: keyboardContext).rowHeight
    return (row * DoubaoLayerMetrics.numericRowHeight / 56.5 * 4).rounded() / 4
  }

  /// 豆包风格按键区顶部空白：四行合计与 26 键四行等高，差值放在顶上（≈3pt）。
  public var doubaoTopSpacer: CGFloat {
    let row = KeyboardLayoutConfiguration.standard(for: keyboardContext).rowHeight
    return max(0, 4 * (row - doubaoRowHeight))
  }

  /// 豆包风格按键内边距：上 3 / 下 4.25（按行高等比）、左右 3.27pt（按屏宽等比）。
  public var doubaoInsets: UIEdgeInsets {
    let rh = doubaoRowHeight
    let h = keyboardContext.doubaoPortraitWidth * DoubaoLayerMetrics.numericHorizontalInsetRatio
    return UIEdgeInsets(top: rh * DoubaoLayerMetrics.numericInsetTop / DoubaoLayerMetrics.numericRowHeight, left: h,
                        bottom: rh * DoubaoLayerMetrics.numericInsetBottom / DoubaoLayerMetrics.numericRowHeight, right: h)
  }

  open func itemInsets(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> UIEdgeInsets {
    if isDoubaoLayout, keyboardContext.interfaceOrientation.isPortrait { return doubaoInsets }
    let config = KeyboardLayoutConfiguration.standard(for: context)
    switch action {
    case .characterMargin, .none: return .zero
    default: return config.buttonInsets
    }
  }

  open func itemSwipes(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> [KeySwipe] {
    if let swipe = context.keyboardSwipe[context.keyboardType]?[action] {
      return swipe
    }
    return []
  }

  open func keyboardReturnAction(for context: KeyboardContext) -> KeyboardAction {
    let proxy = context.textDocumentProxy
    let returnType = proxy.returnKeyType?.keyboardReturnKeyType
    if let returnType { return .primary(returnType) }
    return .primary(.return)
  }

  /**
   应用于顶行的附加 trailing 操作。
   */
  open func topTrailingActions(
    for actions: KeyboardActionRows,
    context: KeyboardContext
  ) -> KeyboardActions {
    return [.backspace]
  }

  /**
   应用于中间行的附加 trailing 操作。
   */
  open func middleTrailingActions(
    for actions: KeyboardActionRows,
    context: KeyboardContext
  ) -> KeyboardActions {
    if isDoubaoLayout { return [.space] }
    let action: KeyboardAction = keyboardContext.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard
      ? .characterOfDark(".")
      : .symbolOfDark(.init(char: "."))
    return [action]
  }

  /**
   应用于下一行(相对与 middle 行)的附加 trailing 操作。
   */
  open func lowerTrailingActions(
    for actions: KeyboardActionRows,
    context: KeyboardContext
  ) -> KeyboardActions {
    let action: KeyboardAction = keyboardContext.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard
      ? .characterOfDark("@")
      : .symbolOfDark(.init(char: "@"))
    return [action]
  }

  /**
   应用于下一行(相对与 middle 行)的附加 leading 操作。
   */
  open func bottomLeadingActions(
    for actions: KeyboardActionRows,
    context: KeyboardContext
  ) -> KeyboardActions {
    if isDoubaoLayout { return [.keyboardType(.classifySymbolicOfLight), .returnLastKeyboard] }
    return [.returnLastKeyboard, .keyboardType(.classifySymbolicOfLight)]
  }

  /**
    最下面一行
   */
  open func bottomTrailingActions(
    for actions: KeyboardActionRows,
    context: KeyboardContext
  ) -> KeyboardActions {
    if isDoubaoLayout {
      let dot: KeyboardAction = keyboardContext.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard ? .character(".") : .symbol(.init(char: "."))
      return [dot, keyboardReturnAction(for: context)]
    }
    return [.space, keyboardReturnAction(for: context)]
  }

  /// 最后面一行（空格所在行）小的按钮(如 `Return` 键)的宽度。
  /// 注意：当系统为最后一行添加了更多的按键，则会使用此宽度
  open func smallBottomWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    // 豆包风格：左右两列连内边距各占 173/943 = 0.1835 行宽（IMG_1427：可见 159px + 两侧各 7px）。
    if isDoubaoLayout, keyboardContext.interfaceOrientation.isPortrait { return .percentage(DoubaoLayerMetrics.numericEdgeColumnRatio) }
    return .percentage(keyboardContext.interfaceOrientation.isPortrait ? 0.165 : 0.135)
  }
}
