//
//  KeyboardAction+Button.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2020-07-01.
//  Copyright © 2020-2023 Daniel Saidi. All rights reserved.
//

import CoreGraphics
import UIKit

public extension KeyboardAction {
  /**
   The action's standard button image.

   该操作的标准按钮图像。
   */
  func standardButtonImage(for context: KeyboardContext) -> UIImage? {
    // if let image = standardButtonTextImageReplacement(for: context) { return image }
    switch self {
    case .backspace: return HamsterUIImage.shared.keyboardBackspace
    case .command: return HamsterUIImage.shared.keyboardCommand
    case .control: return HamsterUIImage.shared.keyboardControl
    case .dictation: return HamsterUIImage.shared.keyboardDictation
    case .dismissKeyboard: return HamsterUIImage.shared.keyboardDismiss
    case .image(_, let imageName, _): return UIImage(named: imageName)
    case .keyboardType(let type):
      if context.keyboardType.isNumber || context.keyboardType.isSymbol {
        return nil
      }
      return type.standardButtonImage
    case .moveCursorBackward: return HamsterUIImage.shared.keyboardLeft
    case .moveCursorForward: return HamsterUIImage.shared.keyboardRight
    case .nextKeyboard: return HamsterUIImage.shared.keyboardGlobe
    case .option: return HamsterUIImage.shared.keyboardOption
//    case .primary(let type): return type.standardButtonImage(for: context.locale)
    case .settings: return HamsterUIImage.shared.keyboardSettings
    case .shift(let currentCasing):
      return currentCasing.standardButtonImage
    case .systemImage(_, let imageName, _): return UIImage(systemName: imageName)
    case .systemSettings: return HamsterUIImage.shared.keyboardSettings
    case .tab: return HamsterUIImage.shared.keyboardTab
    default: return nil
    }
  }

  /**
   The action's standard button text.

   该操作的标准按钮文本。
   */
  func standardButtonText(for context: KeyboardContext) -> String? {
    switch self {
    case .character(let char), .characterOfDark(let char):
      // 中文输入法显示大写
      if context.keyboardType.isChinese, context.showUppercasedCharacterOnChineseKeyboard {
        return char.uppercased()
      }
      return char
    case .emoji(let emoji): return emoji.char
    case .emojiCategory(let cat): return cat.fallbackDisplayEmoji.char
    case .keyboardType(let type):
      // 3.2.66：液态玻璃中文九键底行第一键改名「数/符」（进数字九宫格，
      // 里面仍可进分类符号键盘）；其他键盘的「123」不动。
      if type == .numericNineGrid, context.keyboardType.isChineseNineGrid,
         context.isLiquidGlassEnabled {
        return "数/符"
      }
      return type.standardButtonText(for: context)
//    case .nextLocale: return context.locale.languageCode?.uppercased()
    case .primary(let type): return type.standardButtonText()
    case .space:
      // 中文键盘“空格”，其他键盘 "space"（与 KeyboardContext.labelTextForSpaceButton 同步）
      return context.keyboardType.isChinese ? "空格" : "space"
    case .returnLastKeyboard: return "返回"
    case .symbol(let symbol), .symbolOfDark(let symbol): return symbol.char
    case .chineseNineGrid(let symbol):
      // 左上角键内部 symbol 仍是 "@#"（动作/配置映射不动），但液态玻璃下
      // 点按只上屏 @、组字中作拼音分隔符，输不了 #，键面只显示 @。
      return symbol.char == "@#" ? "@" : symbol.char
    case .cleanSpellingArea: return "重输"
    case .delimiter: return "分词"
    case .aiPolish: return "AI"
    case .clipboardHistory: return "历史"
    default: return nil
    }
  }

  /**
   The action's standard button text image replacement, if
   the text represents an image asset.

   如果该操作的文本代表图像资源，则该操作的文本使用图像替换。
   */
  /// 是否九键左上角「@#」键（空闲上屏 @，组字中作拼音分隔符）。
  var isChineseNineGridAtKey: Bool {
    if case .chineseNineGrid(let symbol) = self { return symbol.char == "@#" }
    return false
  }

  /// 九键左上角键的键面/气泡文字：组字中显示「分隔」，空闲显示「@」；
  /// 不是该键时返回 nil。纯函数，供键面观察与按下气泡共用。
  func chineseNineGridAtKeyLabel(isComposing: Bool) -> String? {
    guard isChineseNineGridAtKey else { return nil }
    return isComposing ? "分隔" : "@"
  }

  func standardButtonTextImageReplacement(for context: KeyboardContext) -> UIImage? {
    switch standardButtonText(for: context) {
//    case "↵", "↳": return HamsterUIImage.shared.keyboardNewline(for: context.locale)
    default: return nil
    }
  }
}
