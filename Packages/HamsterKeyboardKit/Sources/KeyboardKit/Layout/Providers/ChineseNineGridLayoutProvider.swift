//
//  File.swift
//
//
//  Created by morse on 2023/9/8.
//

import UIKit

/// 中文九宫格布局
public class ChineseNineGridLayoutProvider: KeyboardLayoutProvider {
  static let actionRows: KeyboardActionRows = [
    [.chineseNineGrid(Symbol(char: "@#")), .chineseNineGrid(Symbol(char: "ABC")), .chineseNineGrid(Symbol(char: "DEF")), .backspace],
    // TODO: 分词
//    [.delimiter, .chineseNineGrid(Symbol(char: "ABC")), .chineseNineGrid(Symbol(char: "DEF")), .backspace],
    [.chineseNineGrid(Symbol(char: "GHI")), .chineseNineGrid(Symbol(char: "JKL")), .chineseNineGrid(Symbol(char: "MNO")), .cleanSpellingArea],
    [.chineseNineGrid(Symbol(char: "PQRS")), .chineseNineGrid(Symbol(char: "TUV")), .chineseNineGrid(Symbol(char: "WXYZ"))],
    // 3.2.21：底行 [123, #+=, 空格]。液态玻璃风格下在空格右侧
    // 追加地球键切英文（见 bottomActions(for:context:)），其他风格保持原样。
    [.keyboardType(.numericNineGrid), .keyboardType(.classifySymbolic), .space],
  ]

  static let insets = UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)

  public var insets: UIEdgeInsets {
    Self.insets
  }

  public func keyboardLayout(for context: KeyboardContext) -> KeyboardLayout {
    let actions = actions(context: context)
    // TODO: 这里添加 swipe 属性
    let items = self.items(for: actions, context: context)
    return KeyboardLayout(itemRows: items)
  }

  public func register(inputSetProvider: InputSetProvider) {
    // TODO: 不需要实现此方法
  }

  open func actions(context: KeyboardContext) -> KeyboardActionRows {
    let inputActions = Self.actionRows
    var result = KeyboardActionRows()
    result.append(inputActions[0])
    result.append(inputActions[1])
    result.append(inputActions[2] + lowerTrailingActions(for: inputActions, context: context))
    result.append(bottomActions(for: inputActions, context: context))
    return result
  }

  /// 九宫格底行。液态玻璃（iOS 26 样式）下在空格右侧追加地球键，
  /// 点击切到英文键盘（与 26 键英文底行的中英切换键对称）；
  /// 其他风格（含豆包）保持原来的 [123, #+=, 空格] 不变。
  open func bottomActions(for actions: KeyboardActionRows, context: KeyboardContext) -> KeyboardActions {
    let row = actions[3]
    guard context.isLiquidGlassEnabled else { return row }
    var result = row
    // 3.2.66：液态玻璃底行第二键由符号键（#+=）改为剪贴板历史；
    // 符号入口保留在数字九宫格内部。豆包等其他风格保持原样。
    if let symbolIndex = result.firstIndex(of: .keyboardType(.classifySymbolic)) {
      result[symbolIndex] = .clipboardHistory
    }
    if let spaceIndex = result.firstIndex(of: .space) {
      result.insert(.aiPolish, at: spaceIndex)
    }
    result.append(.keyboardType(.alphabetic(.lowercased)))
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

  /// 豆包风格（iPhone 竖屏非浮动）：与数字九宫格（IMG_1427）同一套网格——左右列 0.1835W、行节距 55.75pt、内边距 3 / 4.25 / 3.27pt。
  /// 九宫格本身没有豆包真机截图，排列沿用本键盘原有的（左符号列、右列 ⌫ / 重输 / 回车竖跨两行），属估值。
  public func isDoubaoLayout(_ context: KeyboardContext) -> Bool {
    context.isDoubaoStyleEnabled && context.deviceType == .phone && !context.isKeyboardFloating && context.interfaceOrientation.isPortrait
  }

  open func item(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> KeyboardLayoutItem {
    let size = itemSize(for: action, row: row, index: index, context: context)
    let insets = isDoubaoLayout(context) ? DoubaoLayerMetrics.gridGeometry(for: context).insets : Self.insets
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
    if isDoubaoLayout(context) { return DoubaoLayerMetrics.gridGeometry(for: context).rowHeight }
    let config = KeyboardLayoutConfiguration.standard(for: context)
    return config.rowHeight
  }

  open func itemInsets(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> UIEdgeInsets {
    let config = KeyboardLayoutConfiguration.standard(for: context)
    switch action {
    case .characterMargin, .none: return .zero
    default: return config.buttonInsets
    }
  }

  open func itemSwipes(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> [KeySwipe] {
    // 3.2.63：中文九宫格划动硬关，任何配置都挂不上按键划动。
    return []
  }

  open func keyboardReturnAction(for context: KeyboardContext) -> KeyboardAction {
    let proxy = context.textDocumentProxy
    let returnType = proxy.returnKeyType?.keyboardReturnKeyType
    if let returnType { return .primary(returnType) }
    return .primary(.return)
  }

  /**
   应用于下一行(相对与 middle 行)的附加 trailing 操作。
   */
  open func lowerTrailingActions(
    for actions: KeyboardActionRows,
    context: KeyboardContext
  ) -> KeyboardActions {
    return [keyboardReturnAction(for: context)]
  }

  /// 最后面一行（空格所在行）小的按钮(如 `Return` 键)的宽度。
  /// 注意：当系统为最后一行添加了更多的按键，则会使用此宽度
  open func smallBottomWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    if isDoubaoLayout(context) { return .percentage(DoubaoLayerMetrics.numericEdgeColumnRatio) }
    return .percentage(context.interfaceOrientation.isPortrait ? 0.165 : 0.135)
  }

  /**
   The system buttons that are shown to the left and right
   of the third row's input buttons on a regular keyboard.

   在普通键盘第三行 input 类型按钮的左右两侧，显示的系统按钮（如删除键，Shift键）的布局 item 的宽度
   */
  open func lowerSystemButtonWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    // 豆包风格（3.2.7 r8，伊森真机 IMG_1430/1431 九键量得：123 = 180–292px、空格 306–636、中英 650–763，943px 宽）：
    // 系统键各 0.1345 行宽（含按键内边距），空格占剩余。3.2.21 起底行
    // 只剩「123」「#+=」两个系统键，中英键已撤，空格吃掉其份额。
    if isDoubaoLayout(context) { return .percentage(0.1345) }
    return .percentage(0.13)
  }
}
