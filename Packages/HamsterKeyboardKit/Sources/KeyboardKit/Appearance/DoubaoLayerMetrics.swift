//
//  DoubaoLayerMetrics.swift
//
//  豆包风格其他键盘层（123 数字、符号页、工具箱、长按弹泡、九宫格）的几何与取色。
//  r7（3.2.6）以伊森同机（iPhone 16 Pro Max，iOS 26，深色，943×2048 缩图，1pt = 2.1432px）真机截图为准：
//  IMG_1424 符号页、IMG_1425/1426 工具箱两页、IMG_1427 123 数字键盘、IMG_1428/1429 长按弹泡。
//  坐标原点：键盘视图顶 = 工具栏按钮中心 y 1347px − 34.25pt = 1273.6px；按键区顶 = 工具栏底（60.5pt，1403.3px）。
//  横向一律按竖屏屏宽 440pt 等比；竖向按「行高 / 56.5」等比（键盘高度滑杆也跟着缩放）。
//  只仿外观与布局：数值是 PIL 量出来的，不含豆包代码或素材，图标用 SF Symbols / 代码绘制。
//

import UIKit

enum DoubaoLayerMetrics {
  /// 竖向缩放：当前行高相对豆包 26 键行高 56.5pt（屏宽 440）的比例，含键盘高度滑杆。
  static func verticalScale(rowHeight: CGFloat, portraitWidth: CGFloat) -> CGFloat {
    let base = DoubaoMetrics.rowHeight(width: portraitWidth)
    guard base > 0 else { return 1 }
    return rowHeight / base * portraitWidth / 440
  }

  // MARK: - 123 数字键盘（IMG_1427）

  /// 四行键顶 1416 / 1535.5 / 1654.5 / 1774.5px、键底 1520 / 1639.5 / 1759 / 1878.5px：
  /// 节距 119.5px = 55.75pt，键高 104px = 48.5pt（比 26 键 45.25pt 高）。
  /// 为了和 26 键整体等高（切换时键盘不跳），按键区顶部留 3pt 空白，四行共 3 + 4×55.75 = 226 = 4×56.5。
  static let numericRowHeight: CGFloat = 55.75
  static let numericTopSpacer: CGFloat = 3
  /// 键在行格内：上 3pt、下 4.25pt（末行键底距键盘底 9.1px）。
  static let numericInsetTop: CGFloat = 3
  static let numericInsetBottom: CGFloat = 4.25
  /// 横向：左右列键可见 159px、中间三列 185px，键缝 13.5–14px，屏边 7px →
  /// 左右列行格 173px = 0.1835W，中间 199px；每侧内边距 7px = 3.27pt。
  static let numericEdgeColumnRatio: CGFloat = 173.0 / 943.0
  static let numericHorizontalInsetRatio: CGFloat = 3.27 / 440
  /// 文字：数字墨迹高 31px（0 键）→ 20.5pt；「空格」「返回」「换行」与 26 键回车同 16pt；「符号」15pt；「@」19pt；左列符号 18pt。
  static let numericDigitFontSize: CGFloat = 20.5
  static let numericAtFontSize: CGFloat = 19
  static let numericSideSymbolFontSize: CGFloat = 18
  /// 左列（% + - *）是一整块功能键色圆角条，4 格各 85.75px = 40pt，格间 1px 分隔线（比底色亮约 11）。
  static func numericSideSeparator(dark: Bool) -> UIColor { dark ? DoubaoStyle.rgb(61, 61, 63) : DoubaoStyle.rgb(170, 175, 182) }

  /// 数字九宫格 / 拼音九宫格共用的豆包风格行几何（行高、顶部空白、按键内边距），随键盘高度滑杆缩放。
  static func gridGeometry(for context: KeyboardContext) -> (rowHeight: CGFloat, topSpacer: CGFloat, insets: UIEdgeInsets) {
    let row = KeyboardLayoutConfiguration.standard(for: context).rowHeight
    let rh = (row * numericRowHeight / 56.5 * 4).rounded() / 4
    let h = context.doubaoPortraitWidth * numericHorizontalInsetRatio
    let insets = UIEdgeInsets(top: rh * numericInsetTop / numericRowHeight, left: h, bottom: rh * numericInsetBottom / numericRowHeight, right: h)
    return (rh, max(0, 4 * (row - rh)), insets)
  }

  /// 豆包 123 左列默认符号（IMG_1427 可见 % + - *，其后为估值）。
  static let numericSideSymbols = ["%", "+", "-", "*", "/", "=", "@", "#", "(", ")"]

  // MARK: - 顶部快捷符号条（123 层与符号页共用，IMG_1424 / IMG_1427）

  /// 符号中心 x 40.5、131、220、307、395、482、570、658.5、744.5、834px：每格 88.2px = 41.1pt，从屏左边起排。
  static let quickSymbols = ["，", "？", "@", ".", "/", "：", "～", "-", "。", "！", "、", "；", "“", "”", "（", "）", "…", "#", "*", "&"]
  static let quickSymbolCellWidth: CGFloat = 41.1
  /// 符号字号同候选字 20pt，中心距键盘顶 40.4pt（r7 第二轮叠图：41.7 时整体低 ≈3px，上移 1.3pt）。
  static let quickSymbolFontSize: CGFloat = 20
  static let quickSymbolCenterY: CGFloat = 40.4
  /// 细竖线 x 842.5px（距右 47.1pt），1pt 宽；「×」墨迹 24px = 11.2pt，中心距右 24.3pt、距键盘顶 40.1pt。
  static let quickSeparatorTrailing: CGFloat = 47.1
  static let quickCloseTrailing: CGFloat = 24.3
  static let quickCloseSize: CGFloat = 11.2
  static let quickCloseCenterY: CGFloat = 40.1

  // MARK: - 符号页（IMG_1424）

  /// 前两行 10 键与 26 键字母键同位同宽、同为字母键色；第三行「123」(7–114px) + 6 键（97px 宽、节距 110.5px，起点 147px）+ ⌫ (830–936px)。
  static let symbolRow3FirstKeyX: CGFloat = 147 / 2.1432
  static let symbolRow3KeyWidth: CGFloat = 97 / 2.1432
  static let symbolRow3KeyPitch: CGFloat = 110.5 / 2.1432
  static let symbolRow3Keys = ["。", "，", "、", "？", "！", "."]
  /// 第四行分类条：蓝色「←」键 x 7–114px、y 1794–1867px（高 34pt，中心距按键区顶 199.8pt）；
  /// 「最近」时钟选中圆 直径 31pt（66px），圆心 x 167px；分类文字格节距 64.3px = 30pt，首个「中」中心 231.5px；文字色 ≈170。
  static let categoryReturnHeight: CGFloat = 34
  static let categoryCenterYInKeysArea: CGFloat = (1830.5 - 1403.3) / 2.1432
  static let categoryRecentCenterX: CGFloat = 167 / 2.1432
  static let categoryRecentDiameter: CGFloat = 31
  static let categoryFirstTextCenterX: CGFloat = 231.5 / 2.1432
  static let categoryPitch: CGFloat = 30
  static func categoryText(dark: Bool) -> UIColor { dark ? DoubaoStyle.rgb(170, 170, 172) : DoubaoStyle.rgb(110, 112, 116) }
  static func categorySelectedBackground(dark: Bool) -> UIColor { dark ? DoubaoStyle.rgb(58, 58, 58) : DoubaoStyle.rgb(249, 249, 251) }
  /// 符号键文字 20pt（「%」墨迹约 27px）。
  static let symbolKeyFontSize: CGFloat = 20
  /// 中文弯引号在真机上是圆头「66/99」形（苹方字形），SF 的是斜楔形：这几个字符改用系统苹方。
  static func symbolFont(for title: String, size: CGFloat) -> UIFont {
    if ["\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}"].contains(title), let font = UIFont(name: "PingFangSC-Regular", size: size) {
      return font
    }
    return UIFont.systemFont(ofSize: size)
  }
  /// 全角标点（，。、？！：；）的墨迹在字身左半边；真机上是居中的（IMG_1424 / IMG_1427 叠图量得右移 ≈10px = 0.22em）。
  static func inkCenteringOffset(for title: String, size: CGFloat) -> CGFloat {
    ["，", "。", "、", "？", "！", "：", "；"].contains(title) ? size * 0.22 : 0
  }

  // MARK: - 工具箱（IMG_1425 / IMG_1426）

  /// 头部「‹」圆钮与右侧头像：与工具栏田字钮 / ∨ 钮同位同大（34pt，中心距键盘顶 34.25pt）。
  /// 磁贴 153×152px = 71.4pt 方，圆角 30px = 14pt；左边距 66px = 30.8pt，横向节距 219.3px = 102.3pt；
  /// 第一行顶距按键区顶 22.25pt，行节距 202px = 94.25pt。
  static let tileSize: CGFloat = 71.4
  static let tileCornerRadius: CGFloat = 14
  static let tileLeading: CGFloat = 30.8
  static let tilePitchX: CGFloat = 102.3
  static let tileFirstRowTop: CGFloat = 22.25
  static let tilePitchY: CGFloat = 94.25
  /// 图标框 21pt（墨迹 45px），中心距磁贴顶 26.3pt；文字 12pt 常规（4 字 101px），中心距磁贴顶 54.6pt。
  static let tileIconSize: CGFloat = 21
  static let tileIconCenterY: CGFloat = 26.3
  static let tileLabelFontSize: CGFloat = 12
  static let tileLabelCenterY: CGFloat = 54.6
  /// 页点：直径 10px = 4.7pt，圆心间距 29px = 13.5pt，中心距按键区顶 212.6pt，水平居中。
  static let pageDotDiameter: CGFloat = 4.7
  static let pageDotSpacing: CGFloat = 13.5
  static let pageDotCenterY: CGFloat = 212.6

  /// 磁贴底色 = 工具栏圆钮色（IMG_1425 磁贴 62 / 底 37，与 IMG_1389 圆钮 58 / 底 32 同差）。
  static func tileBackground(dark: Bool) -> UIColor { DoubaoStyle.toolbarButtonBackground(dark: dark) }
  static func tilePressedBackground(dark: Bool) -> UIColor { DoubaoStyle.toolbarButtonPressedBackground(dark: dark) }
  /// 图标近白 ≈230，文字 ≈190（深色）；浅色为估值。
  static func tileIcon(dark: Bool) -> UIColor { dark ? DoubaoStyle.rgb(230, 230, 232) : DoubaoStyle.rgb(40, 40, 42) }
  static func tileLabel(dark: Bool) -> UIColor { dark ? DoubaoStyle.rgb(190, 190, 192) : DoubaoStyle.rgb(90, 90, 94) }
  static func pageDot(dark: Bool, active: Bool) -> UIColor {
    if dark { return active ? DoubaoStyle.rgb(170, 170, 170) : DoubaoStyle.rgb(74, 74, 76) }
    return active ? DoubaoStyle.rgb(120, 120, 124) : DoubaoStyle.rgb(198, 200, 204)
  }

  // MARK: - 长按弹泡（IMG_1428「，。」/ IMG_1429「U」）

  /// 弹泡主体高 115px = 53.7pt，底边在按键顶上方 13px = 6pt（与行间缝一致），下方用与按键同宽的「柄」连到按键底。
  /// r7 第二轮按像素重量（IMG_1429 U：主体 547–744px、蓝块 560–639；IMG_1428：主体 119–416px、蓝块 249–320）：
  /// 主体左右内边距 13px = 6.07pt，格间距 12px = 5.6pt；字母格宽 = 按键可见宽（80px），标点单字格 72px = 33.6pt，「换行」105px = 49pt。
  /// 标点键：选中格中心对准按键中心；字母键：选中格整体再左移一个格间距（蓝块左边在按键左边外 12px）。
  /// 选项格高 89px = 41.5pt、上下各 ≈6pt；选中格 = 实心蓝（同蓝色回车键），圆角约 6pt；主体底色深色 ≈108（比字母键 94 亮），浅色为白（估值）。
  static let calloutBodyHeight: CGFloat = 53.7
  static let calloutBodyGap: CGFloat = 6
  static let calloutPadding: CGFloat = 6.07
  static let calloutSpacing: CGFloat = 5.6
  static let calloutSymbolCellWidth: CGFloat = 33.6
  static let calloutLetterShift: CGFloat = 5.6
  static let calloutCellHeight: CGFloat = 41.5
  static let calloutWideCellWidth: CGFloat = 49
  static let calloutCellCornerRadius: CGFloat = 6
  static let calloutLetterFontSize: CGFloat = 21
  static let calloutWordFontSize: CGFloat = 16
  static func calloutBackground(dark: Bool) -> UIColor { dark ? DoubaoStyle.rgb(108, 108, 110) : .white }
  // 九宫格长按横条（3.2.7 r8，伊森真机 IMG_1434/1435，943px 宽 ≈ 2.143px/pt）。
  static let stripHeight: CGFloat = 51.8
  static let stripGap: CGFloat = 5.1
  static let stripPadding: CGFloat = 9.2
  static let stripCellPitch: CGFloat = 27.75
  static let stripCellWidth: CGFloat = 27.5
  static let stripCellHeight: CGFloat = 36
  static let stripScreenMargin: CGFloat = 4.2
  static let stripCornerRadius: CGFloat = 9
  static let stripFontSize: CGFloat = 17
  /// 深色横条底色无真机参考（估值，同 26 键弹泡）。
  static func stripBackground(dark: Bool) -> UIColor { calloutBackground(dark: dark) }
}

/// 键盘扩展自己沙盒里的本机设置（不需要完全访问；不写组目录）。
/// 记下「改的时候主 App 设置是多少」：主 App 之后又改了同一项，就以主 App 为准、丢掉本机值。
enum DoubaoLocalSettings {
  private static let defaults = UserDefaults.standard
  private static let heightKey = "hamster.doubao.local.keyboardHeightScale"
  private static let heightBaseKey = "hamster.doubao.local.keyboardHeightScale.base"
  private static let typeKey = "hamster.doubao.local.keyboardType"
  private static let typeBaseKey = "hamster.doubao.local.keyboardType.base"
  private static let recentSymbolsKey = "hamster.doubao.local.recentSymbols"

  static func heightScale(base: Double) -> Double {
    guard defaults.object(forKey: heightKey) != nil, defaults.double(forKey: heightBaseKey) == base else { return base }
    return defaults.double(forKey: heightKey)
  }

  static func setHeightScale(_ value: Double, base: Double) {
    defaults.set(value, forKey: heightKey)
    defaults.set(base, forKey: heightBaseKey)
  }

  static func keyboardType(base: String?) -> String? {
    guard let value = defaults.string(forKey: typeKey), defaults.string(forKey: typeBaseKey) == (base ?? "") else { return nil }
    return value
  }

  static func setKeyboardType(_ value: String, base: String?) {
    defaults.set(value, forKey: typeKey)
    defaults.set(base ?? "", forKey: typeBaseKey)
  }

  /// 符号页「最近」：默认是 IMG_1424 截图里那 20 个。
  static var recentSymbols: [String] {
    get { defaults.stringArray(forKey: recentSymbolsKey) ?? ["_", "—", ";", "#", "%", "&", "^", "*", "+", "=", "-", "/", ":", "～", "(", ")", "…", "@", "“", "”"] }
    set { defaults.set(Array(newValue.prefix(40)), forKey: recentSymbolsKey) }
  }

  static func noteSymbolUsed(_ symbol: String) {
    var list = recentSymbols
    list.removeAll { $0 == symbol }
    list.insert(symbol, at: 0)
    recentSymbols = list
  }
}

extension Notification.Name {
  /// 工具箱「键盘调节」/「键盘选择」改了本机设置后，请控制器重建键盘视图。
  static let hamsterDoubaoRebuildKeyboard = Notification.Name("hamster.doubao.rebuildKeyboard")
  /// 豆包风格长按空格「移动光标」模式开/关（userInfo["active"]: Bool）。
  static let hamsterDoubaoCursorMode = Notification.Name("hamster.doubao.cursorMode")
}
