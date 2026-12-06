//
//  DoubaoStyle.swift
//
//  「豆包风格」外观的取色与尺寸常量。
//  只仿外观与布局：所有数值由豆包输入法 iOS 版截图用 PIL 取色/量得（见各处注释），
//  不含豆包任何代码或素材；图标一律用 SF Symbols 或代码绘制。
//
//  参考（全部是 iOS 版）：浅色取色用 App Store 截图（as1 / as6，1284px 宽官方图）；
//  几何用真机截图 ref3（深色，430pt 宽设备）和 appinn 深色截图（390pt 宽，3x），两者按屏宽比例一致；
//  旧的 ref4 / ref2 是安卓版（底部 ∨ + 地球是安卓导航栏），只作辅助。
//  键盘底色不自己画：沿用近乎透明的背景，让系统键盘底色透上来
//  （实测浅色 225,226,230 与豆包截图的 225,226,230 一致，且不会和系统地球键那条出现分界）。
//

import UIKit

enum DoubaoStyle {
  // MARK: - 按键底色

  /// 字母键 / 空格 / ，。键 / 中英键：浅色纯白（ref4 取色 255,255,255）。
  static let lightKey = UIColor.white
  /// 字母键按下：浅色用功能键的灰（豆包上滑示意图里按下的键变灰）。
  static let lightKeyPressed = rgb(187, 194, 200)
  /// 功能键（⇧ ⌫ 符号 123 换行）：浅色 r3 真机（IMG_1388）取色 188,193,199；
  /// 我们 3.2.1 设 190,193,198 在同机截图里显示为 191,192,197，按这个偏差反推设 187,194,200。
  static let lightFunctionKey = rgb(187, 194, 200)
  /// 功能键按下：浅色变白（与系统键盘一致）。
  static let lightFunctionKeyPressed = UIColor.white

  /// 字母键 / 空格 / ，。/ 中英：深色 r3 真机（iPhone 16 Pro Max，iOS 26，IMG_1389）取色 94,94,94 = #5E5E5E。
  static let darkKey = rgb(94, 94, 94)
  static let darkKeyPressed = rgb(49, 49, 49)
  /// 功能键（⇧ ⌫ 符号 123 换行）：深色 r3 真机取色 49,49,49 = #313131。
  static let darkFunctionKey = rgb(49, 49, 49)
  static let darkFunctionKeyPressed = rgb(94, 94, 94)

  /// 蓝色回车键（发送/搜索/前往/完成…）：iOS App Store 截图 as6 / as1 取色 71,126,255 = #477EFF。按下色为估值。
  static let returnBlue = rgb(71, 126, 255)
  static let returnBluePressed = rgb(52, 100, 214)

  // MARK: - 文字 / 图标

  /// 按键主文字：浅色纯黑（ref4 0,0,0），深色纯白。
  static func keyForeground(dark: Bool) -> UIColor { dark ? .white : .black }

  /// 中英键上的大「中」：r3 真机最深处浅色 42、深色 230（不是纯黑/纯白；按 3.2.1 同机截图的渲染偏差反推）。
  static func chineseEnglishPrimary(dark: Bool) -> UIColor { dark ? rgb(228, 228, 228) : rgb(40, 40, 40) }

  /// 中英键上的小「英」与弧形箭头：r3 真机浅色 185、深色 140（反推设值 191 / 135）。
  static func secondaryGlyph(dark: Bool) -> UIColor { dark ? rgb(135, 135, 135) : rgb(191, 191, 191) }

  /// ，。键上的小「。」：r3 真机浅色 141、深色 160（反推设值 145 / 158）。
  static func periodGlyph(dark: Bool) -> UIColor { dark ? rgb(158, 158, 158) : rgb(145, 145, 145) }

  /// 空格中间的声波图标：r3 真机浅色最深 101、深色最亮 193（反推设值 110 / 190）。
  static func spaceWave(dark: Bool) -> UIColor { dark ? rgb(190, 190, 190) : rgb(110, 110, 110) }

  // MARK: - 阴影

  /// 按键底部细阴影（约 1pt 硬边）：r3 真机浅色在 226 的底色上压到 155（≈ 黑 31%）；深色 32 → 20（≈ 黑 37%）。
  static func keyShadow(dark: Bool) -> UIColor { dark ? UIColor.black.withAlphaComponent(0.37) : UIColor.black.withAlphaComponent(0.31) }
  static let keyShadowOffset: CGFloat = 1

  // MARK: - 工具栏（未输入时）

  /// 圆形按钮 / 「点击说话」胶囊 / 右侧 ∨ 底色：r3 真机浅色 249,249,251 = #F9F9FB，深色 58,58,58 = #3A3A3A。
  static func toolbarButtonBackground(dark: Bool) -> UIColor { dark ? rgb(58, 58, 58) : rgb(249, 249, 251) }
  /// 按下色为估值。
  static func toolbarButtonPressedBackground(dark: Bool) -> UIColor { dark ? rgb(80, 80, 80) : lightKeyPressed }
  /// 工具栏图标、∨ 与「点击说话」文字：r3 真机浅色最深约 106~118、深色最亮约 165~173
  /// （3.2.1 设 119 / 205 在同机截图里显示为 102~106 / 217~222，按偏差反推设 125 / 155）。
  static func toolbarForeground(dark: Bool) -> UIColor { dark ? rgb(155, 155, 155) : rgb(125, 125, 126) }

  // MARK: - 候选栏

  /// 候选字 20pt 常规（r4 真机「文职人员」墨迹 156×37px，模拟器 20pt 为 157×37px；试过 19.75pt 反而变宽到 161px，弃用）；首选字号不放大。
  static let candidateFontSize: CGFloat = 20
  static let preferredCandidateFontSize: CGFloat = 20
  static func candidateText(dark: Bool) -> UIColor { dark ? .white : .black }
  /// r4 真机（IMG_1394/1395，输入 wzry）：浅色首选 = 白色圆角底 + 蓝字（字芯取色 86,130,228，比 3.2.2 的 #477EFF 同机显示略偏青，
  /// 按偏差反推设 66,133,255）；深色首选 = 实心蓝底 69,111,209 + 白字（3.2.2 误为灰底蓝字）。
  static func preferredCandidateText(dark: Bool) -> UIColor { dark ? .white : rgb(66, 133, 255) }
  static func preferredCandidateBackground(dark: Bool) -> UIColor { dark ? rgb(69, 111, 209) : .white }
  /// 拼音预编辑行「w'z'r'y」：r4 真机为主文字色（浅色纯黑、深色纯白）。
  static func preeditText(dark: Bool) -> UIColor { dark ? .white : .black }
  /// 候选区与「∨」之间的细竖线：r4 真机线芯浅色 198（底 226）、深色 71（底 32），宽约 2.1px = 1pt。
  static func candidateSeparator(dark: Bool) -> UIColor { dark ? rgb(71, 71, 71) : rgb(197, 198, 202) }
  /// 候选栏「∨」：r4 真机线芯浅色约 32、深色约 224（比候选字略淡）。
  static func candidateChevron(dark: Bool) -> UIColor { dark ? rgb(224, 224, 224) : rgb(32, 32, 34) }

  // MARK: - 回车键（输入框为空时变灰，App Store as3 取色）

  /// 输入框为空：底色同功能键（as3 189,194,200 ≈ 功能键 #BEC1C6），文字灰（as3 字最深处约 123,126,131，取 125,128,133）；深色为估值。
  static func disabledReturnBackground(dark: Bool) -> UIColor { dark ? darkFunctionKey : lightFunctionKey }
  static func disabledReturnText(dark: Bool) -> UIColor { dark ? rgb(140, 140, 140) : rgb(125, 128, 133) }

  static func phoneticText(dark: Bool) -> UIColor { dark ? rgb(190, 190, 190) : rgb(110, 110, 110) }

  // MARK: - 按下气泡（无尖角的圆角矩形浮在按键正上方；豆包设置页「上滑输入」示意图量得）

  /// 气泡宽 ≈ 键宽 × 1.45，高 ≈ 键高 × 1.25，底边距按键顶约 1.5pt，圆角约为气泡宽的 0.16。
  static let calloutWidthScale: CGFloat = 1.45
  static let calloutHeightScale: CGFloat = 1.25
  static let calloutGap: CGFloat = 1.5

  // MARK: - 辅助

  static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
    UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
  }
}

/// 豆包风格几何。r3 起以 iPhone 16 Pro Max（440pt，iOS 26）真机截图 IMG_1388/1389 为准
/// （1320×2868 缩到 943×2048，1pt = 2.1432px），全部按竖屏屏宽等比换算。
enum DoubaoMetrics {
  /// 行距：Q→A→Z→底行 键顶间距 121px = 56.46pt → 56.5pt（0.1284W）。
  static let rowHeightRatio: CGFloat = 56.5 / 440
  /// 按键上 / 下内边距：键高 97px = 45.25pt；最下一排键底距键盘底只有约 3.5pt（真机比对算出），
  /// 所以内边距上 7.75、下 3.5（合计 11.25 = 56.5 − 45.25），整排键相对行格偏下。
  static let insetTopRatio: CGFloat = 7.75 / 440
  static let insetBottomRatio: CGFloat = 3.5 / 440
  /// 圆角：真机角部轮廓与 3.2.1 的 8.5pt 一致（0.0193W）。
  static let cornerRadiusRatio: CGFloat = 0.0193
  /// 键盘顶 → 第一排键顶：真机 68.3pt；工具栏高 = 68.3 − 上内边距 7.75 ≈ 60.5pt。
  static let toolbarHeightRatio: CGFloat = 60.5 / 440

  static func rowHeight(width: CGFloat) -> CGFloat { (width * rowHeightRatio * 4).rounded() / 4 }
  static func insetTop(width: CGFloat) -> CGFloat { (width * insetTopRatio * 4).rounded() / 4 }
  static func insetBottom(width: CGFloat) -> CGFloat { (width * insetBottomRatio * 4).rounded() / 4 }
  static func toolbarHeight(width: CGFloat) -> CGFloat { (width * toolbarHeightRatio * 2).rounded() / 2 }
  /// 按键横向内边距：真机字母键可见宽 82px = 38.26pt、节距 44pt → 每侧 2.875pt（0.00653W，不取整）。
  /// 只缩小按键的可见底板，KeyboardButton 本身仍铺满整个节距，触控热区覆盖键缝。
  static let horizontalInsetRatio: CGFloat = 2.875 / 440
  static func horizontalInset(width: CGFloat) -> CGFloat { width * horizontalInsetRatio }
  static func cornerRadius(width: CGFloat) -> CGFloat { ((width * cornerRadiusRatio) * 2).rounded() / 2 }

  // 工具栏（r3 真机）：左圆钮 x 26–98px、胶囊 124–363px、右 ∨ 844–916px，高均 73px；中心 y 距键盘顶 34.25pt。
  /// 圆钮直径 = 胶囊高 = ∨ 直径：73px = 34pt（0.0773W）。
  static func toolbarButtonDiameter(width: CGFloat) -> CGFloat { (width * 34 / 440).rounded() }
  /// 胶囊宽：240px = 112pt（0.2545W）。
  static func toolbarPillWidth(width: CGFloat) -> CGFloat { (width * 112 / 440).rounded() }
  /// 圆钮左边距 / ∨ 右边距：12pt（0.0273W）。
  static func toolbarSideMargin(width: CGFloat) -> CGFloat { (width * 12 / 440 * 2).rounded() / 2 }
  /// 圆钮与胶囊间距：12pt。
  static func toolbarSpacing(width: CGFloat) -> CGFloat { (width * 12 / 440 * 2).rounded() / 2 }
  /// 按钮中心距工具栏顶 34.25pt，工具栏高 60.5 → 相对中线下移 4pt。
  static let toolbarButtonDownShift: CGFloat = 4
}

/// 豆包风格候选栏（输入拼音时）几何。r4 以 iPhone 16 Pro Max 真机截图 IMG_1394/1395（备忘录，输入 wzry）为准，
/// 943 宽下 1pt = 2.1432px，键盘顶在 y = 1273.1px。竖向值相对键盘顶、按工具栏高 60.5pt 等比；横向值按竖屏屏宽 440pt 等比。
enum DoubaoCandidateMetrics {
  /// 拼音行：15.25pt 常规（x 高 18px、「w'z'r'y」墨迹宽 95px），基线距键盘顶 17.75pt，左边距 6.75pt（墨迹起点 16px）。
  /// （第一轮模拟器 16pt 墨迹宽 100px、x 高 19px，按比例缩到 15.25pt。）
  static let preeditFontSize: CGFloat = 15.25
  static let preeditBaseline: CGFloat = 17.75
  static let preeditLeading: CGFloat = 6.75
  /// 候选 cell（= 首选高亮块）：顶 24.45pt、高 32pt（y 1326.1–1394.6px），左缘 3.2pt（x 6.9px），
  /// 宽 = 文字宽 + 15pt（4 字 91.7pt），相邻间距 6.1pt（文字节距 97.8pt），圆角 4.5pt。
  static let cellTop: CGFloat = 24.45
  static let cellHeight: CGFloat = 32
  static let leading: CGFloat = 3.2
  static let cellHorizontalPadding: CGFloat = 15
  static let interitemSpacing: CGFloat = 6.1
  static let cornerRadius: CGFloat = 4.5
  /// 细竖线：中心 x 距右边 51.6pt（x 832px），宽 1pt，高 18.1pt，中心距键盘顶 41.5pt。
  /// 候选区在线左 7.5pt 处截止（半个 cell 内边距）：完整候选的文字离线约 10pt，放不下的候选也不压到线上。
  static let separatorTrailing: CGFloat = 51.6
  static let candidatesClipGap: CGFloat = 7.5
  static let separatorHeight: CGFloat = 18.1
  static let separatorCenterY: CGFloat = 41.5
  /// 「∨」：墨迹 15.4×8.4pt、线宽 1.6pt，中心 x 距右边 24.3pt（x 891px）、中心距键盘顶 41.7pt。
  static let chevronWidth: CGFloat = 15.4
  static let chevronHeight: CGFloat = 8.4
  static let chevronLineWidth: CGFloat = 1.6
  static let chevronTrailing: CGFloat = 24.3
  static let chevronCenterY: CGFloat = 41.7

  /// 竖向等比系数（横屏工具栏 44pt 时整体压缩）。
  static func verticalScale(toolbarHeight: CGFloat, portraitWidth: CGFloat) -> CGFloat {
    let portraitToolbar = DoubaoMetrics.toolbarHeight(width: portraitWidth)
    guard portraitToolbar > 0 else { return 1 }
    return min(toolbarHeight / portraitToolbar, 1) * portraitWidth / 440
  }
}
