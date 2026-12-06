//
//  DoubaoGlyphView.swift
//
//  豆包风格按键上的自绘图形：「，。」键、空格中间的声波图标、「中/英」切换键。
//  全部用 Core Graphics 代码绘制（位置、尺寸按 ref4.jpg 量得），不使用任何豆包素材。
//

import UIKit

final class DoubaoGlyphView: UIView {
  enum Kind: Equatable {
    /// 「，。」键：上小「。」下「，」（英文键盘为上「.」下「,」）。
    case commaPeriod(chinese: Bool)
    /// 空格键中间的声波小图标（5 根竖条）。
    case spaceWave
    /// 数字九宫格空格键上的「␣」图标（代码画的开口向上的细括号）。
    case spaceBar
    /// 「中/英」切换键：大字是当前语言，小字是另一种语言，中间两段弧形箭头。
    case chineseEnglish(chineseActive: Bool)
  }

  let kind: Kind
  private var primaryColor: UIColor
  private var isDark: Bool

  init(kind: Kind, primaryColor: UIColor, isDark: Bool) {
    self.kind = kind
    self.primaryColor = primaryColor
    self.isDark = isDark
    super.init(frame: .zero)
    isOpaque = false
    backgroundColor = .clear
    contentMode = .redraw
    isUserInteractionEnabled = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func update(primaryColor: UIColor, isDark: Bool) {
    guard primaryColor != self.primaryColor || isDark != self.isDark else { return }
    self.primaryColor = primaryColor
    self.isDark = isDark
    setNeedsDisplay()
  }

  override func draw(_ rect: CGRect) {
    let bounds = self.bounds
    guard bounds.width > 0, bounds.height > 0 else { return }
    switch kind {
    case .commaPeriod(let chinese):
      drawCommaPeriod(in: bounds, chinese: chinese)
    case .spaceWave:
      drawSpaceWave(in: bounds)
    case .spaceBar:
      drawSpaceBar(in: bounds)
    case .chineseEnglish(let chineseActive):
      drawChineseEnglish(in: bounds, chineseActive: chineseActive)
    }
  }

  // MARK: - 「，。」

  /// r3 按 iPhone 16 Pro Max 真机量得（键高 45.25pt）：「。」外径约 4.2pt、圆心在键高 0.335 处；
  /// 「，」整体约 3.3×6.1pt，顶部在键高 0.598 处（头部圆心约 0.626）。
  private func drawCommaPeriod(in bounds: CGRect, chinese: Bool) {
    let w = bounds.width
    let h = bounds.height
    let unit = min(h / 51, 1.25)

    // 上：句号
    let periodCenter = CGPoint(x: w / 2, y: h * 0.335)
    let periodColor = DoubaoStyle.periodGlyph(dark: isDark)
    if chinese {
      let ring = UIBezierPath(arcCenter: periodCenter, radius: 1.9 * unit, startAngle: 0, endAngle: .pi * 2, clockwise: true)
      ring.lineWidth = 0.9 * unit
      periodColor.setStroke()
      ring.stroke()
    } else {
      let dot = UIBezierPath(arcCenter: periodCenter, radius: 1.3 * unit, startAngle: 0, endAngle: .pi * 2, clockwise: true)
      periodColor.setFill()
      dot.fill()
    }

    // 下：逗号（圆头 + 向左下弯的尾巴）
    let r = 1.4 * unit
    let head = CGPoint(x: w / 2, y: h * 0.626)
    primaryColor.setFill()
    UIBezierPath(arcCenter: head, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true).fill()
    let tail = UIBezierPath()
    tail.move(to: CGPoint(x: head.x + r * 0.55, y: head.y))
    tail.addQuadCurve(
      to: CGPoint(x: head.x - r * 0.9, y: head.y + r * 3.4),
      controlPoint: CGPoint(x: head.x + r * 1.0, y: head.y + r * 2.2))
    tail.lineWidth = r * 0.9
    tail.lineCapStyle = .round
    primaryColor.setStroke()
    tail.stroke()
  }

  // MARK: - 空格声波

  /// r3 真机（IMG_1388）：5 根竖条，宽约 2.1pt、中心距 4.43pt，高约 5.2 / 8.2 / 14.2 / 8.2 / 5.0pt，
  /// 整体约 20×14.5pt，居中（3.2.1 的 25.3×15.9pt、条宽 3.3pt 偏大偏粗）。
  private func drawSpaceWave(in bounds: CGRect) {
    let heights: [CGFloat] = [5.2, 8.2, 14.2, 8.2, 5.0]
    let barWidth: CGFloat = 2.1
    let pitch: CGFloat = 4.43
    let totalWidth = pitch * CGFloat(heights.count - 1) + barWidth
    let startX = bounds.midX - totalWidth / 2
    DoubaoStyle.spaceWave(dark: isDark).setFill()
    for (i, height) in heights.enumerated() {
      let rect = CGRect(x: startX + CGFloat(i) * pitch, y: bounds.midY - height / 2, width: barWidth, height: height)
      UIBezierPath(roundedRect: rect, cornerRadius: barWidth / 2).fill()
    }
  }

  // MARK: - 数字九宫格空格「␣」

  /// 豆包 iOS 数字九宫格空格键（r_num9_full 截图）：一条细横线两端短竖起，约 17×5pt，线宽约 1.6pt，居中略偏下。估值。
  private func drawSpaceBar(in bounds: CGRect) {
    let width: CGFloat = 17
    let height: CGFloat = 5
    let lineWidth: CGFloat = 1.6
    let midY = bounds.midY + 2
    let path = UIBezierPath()
    path.move(to: CGPoint(x: bounds.midX - width / 2, y: midY - height / 2))
    path.addLine(to: CGPoint(x: bounds.midX - width / 2, y: midY + height / 2))
    path.addLine(to: CGPoint(x: bounds.midX + width / 2, y: midY + height / 2))
    path.addLine(to: CGPoint(x: bounds.midX + width / 2, y: midY - height / 2))
    path.lineWidth = lineWidth
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    primaryColor.setStroke()
    path.stroke()
  }

  // MARK: - 中/英

  /// r3 按 iPhone 16 Pro Max 真机量得：整个图形约 21×21pt（3.2.1 的 24.7×24.3pt 大 15%），水平居中、比键中心高约 1pt。
  /// 以「键中心上移 1pt」为原点（pt）：「中」14pt 中粗、中心 (−5.1, −4.25)；「英」11pt、中心 (+5.1, +5.1)；
  /// 右上「┐」x +2.1…+8.25、y −7.0…−2.1；左下「└」x −8.65…−2.8、y +3.2…+8.5（3.2.1 位置整体 ×0.85）。
  /// 「中」不是纯黑 / 纯白（真机最深 42 / 最亮 230）。
  private func drawChineseEnglish(in bounds: CGRect, chineseActive: Bool) {
    let cx = bounds.midX
    let cy = bounds.midY - 1
    let primary = DoubaoStyle.chineseEnglishPrimary(dark: isDark)
    let secondary = DoubaoStyle.secondaryGlyph(dark: isDark)

    let bigText = chineseActive ? "中" : "英"
    let smallText = chineseActive ? "英" : "中"
    drawCentered(bigText, font: .systemFont(ofSize: 14, weight: .semibold), color: primary, center: CGPoint(x: cx - 5.1, y: cy - 4.25))
    drawCentered(smallText, font: .systemFont(ofSize: 11, weight: .regular), color: secondary, center: CGPoint(x: cx + 5.1, y: cy + 5.1))

    let lineWidth: CGFloat = 1.0
    let radius: CGFloat = 2.6

    let topRight = UIBezierPath()
    let trCorner = CGPoint(x: cx + 8.25, y: cy - 7.0)
    topRight.move(to: CGPoint(x: cx + 2.1, y: trCorner.y))
    topRight.addLine(to: CGPoint(x: trCorner.x - radius, y: trCorner.y))
    topRight.addQuadCurve(to: CGPoint(x: trCorner.x, y: trCorner.y + radius), controlPoint: trCorner)
    topRight.addLine(to: CGPoint(x: trCorner.x, y: cy - 2.1))

    let bottomLeft = UIBezierPath()
    let blCorner = CGPoint(x: cx - 8.65, y: cy + 8.5)
    bottomLeft.move(to: CGPoint(x: blCorner.x, y: cy + 3.2))
    bottomLeft.addLine(to: CGPoint(x: blCorner.x, y: blCorner.y - radius))
    bottomLeft.addQuadCurve(to: CGPoint(x: blCorner.x + radius, y: blCorner.y), controlPoint: blCorner)
    bottomLeft.addLine(to: CGPoint(x: cx - 2.8, y: blCorner.y))

    secondary.setStroke()
    for path in [topRight, bottomLeft] {
      path.lineWidth = lineWidth
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      path.stroke()
    }
  }

  private func drawCentered(_ text: String, font: UIFont, color: UIColor, center: CGPoint) {
    let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    let size = attributed.size()
    attributed.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
  }
}

/// 豆包风格工具栏用的代码自绘图标（不使用任何豆包素材）。
enum DoubaoGlyphs {
  /// 「田字四叶」图标：2×2 四个描边花瓣，每瓣是三个角全圆、朝向中心的一角为小圆角的方块（App Store as1 工具栏左钮的样子）。
  /// 返回 template 图，颜色由 tintColor 决定。
  static func fourPetalImage(side: CGFloat, lineWidth: CGFloat) -> UIImage {
    let size = CGSize(width: side, height: side)
    let renderer = UIGraphicsImageRenderer(size: size)
    let image = renderer.image { context in
      let cg = context.cgContext
      cg.setStrokeColor(UIColor.black.cgColor)
      cg.setLineWidth(lineWidth)
      let gap = side * 0.1
      let petal = (side - gap) / 2
      let half = lineWidth / 2
      let big = petal / 2 - half
      // r2：朝向中心的内角更尖（几乎直角，只留 0.5pt 让描边转角不发虚）。
      let small: CGFloat = 0.5
      for (col, row) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
        let origin = CGPoint(x: CGFloat(col) * (petal + gap), y: CGFloat(row) * (petal + gap))
        let rect = CGRect(origin: origin, size: CGSize(width: petal, height: petal)).insetBy(dx: half, dy: half)
        // 朝向中心的那个角用小圆角
        let tl = (col == 1 && row == 1) ? small : big
        let tr = (col == 0 && row == 1) ? small : big
        let bl = (col == 1 && row == 0) ? small : big
        let br = (col == 0 && row == 0) ? small : big
        cg.addPath(roundedRectPath(rect, tl: tl, tr: tr, br: br, bl: bl))
        cg.strokePath()
      }
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  /// 删除键图标（代码自绘，template 图）：左侧尖头的圆角五边形 + 中间 ×。
  /// r3 按 iPhone 16 Pro Max 真机量得整体约 22×16.8pt（3.2.1 的 24.2×18 大 8%），线宽约 1.6pt。
  static let cachedDeleteImage: UIImage = deleteImage()

  /// 「点击说话」里的麦克风（代码自绘，template 图）：胶囊 + U 形托 + 短立杆。
  /// r3 按 iPhone 16 Pro Max 真机量得约 14.9×18.6pt（3.2.1 的 16.2×20.4 大 9%），线宽约 1.5pt。
  static func micImage(width: CGFloat = 14.9, height: CGFloat = 18.6, lineWidth: CGFloat = 1.5) -> UIImage {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
    let image = renderer.image { context in
      let cg = context.cgContext
      cg.setStrokeColor(UIColor.black.cgColor)
      cg.setLineWidth(lineWidth)
      cg.setLineCap(.round)
      cg.setLineJoin(.round)
      let half = lineWidth / 2
      let midX = width / 2
      // 胶囊
      let capsuleWidth = width * 0.5
      let capsule = CGRect(x: midX - capsuleWidth / 2, y: half, width: capsuleWidth, height: height * 0.6)
      cg.addPath(UIBezierPath(roundedRect: capsule, cornerRadius: capsuleWidth / 2).cgPath)
      cg.strokePath()
      // U 形托：两侧从胶囊中部高度开始，底部半圆
      let uTop = height * 0.4
      let uRadius = width / 2 - half
      let uCenterY = height * 0.78 - uRadius
      cg.move(to: CGPoint(x: half, y: uTop))
      cg.addLine(to: CGPoint(x: half, y: uCenterY))
      cg.addArc(center: CGPoint(x: midX, y: uCenterY), radius: uRadius, startAngle: .pi, endAngle: 0, clockwise: true)
      cg.addLine(to: CGPoint(x: width - half, y: uTop))
      cg.strokePath()
      // 立杆
      cg.move(to: CGPoint(x: midX, y: uCenterY + uRadius))
      cg.addLine(to: CGPoint(x: midX, y: height - half))
      cg.strokePath()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  static func deleteImage(width: CGFloat = 22, height: CGFloat = 16.8, lineWidth: CGFloat = 1.6) -> UIImage {
    let size = CGSize(width: width, height: height)
    let renderer = UIGraphicsImageRenderer(size: size)
    let image = renderer.image { context in
      let cg = context.cgContext
      cg.setStrokeColor(UIColor.black.cgColor)
      cg.setLineWidth(lineWidth)
      cg.setLineJoin(.round)
      cg.setLineCap(.round)
      let half = lineWidth / 2
      let r = CGRect(origin: .zero, size: size).insetBy(dx: half, dy: half)
      let bodyLeft = r.minX + r.height * 0.5
      let radius: CGFloat = 3
      let path = CGMutablePath()
      path.move(to: CGPoint(x: bodyLeft, y: r.minY))
      path.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY))
      path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + radius), radius: radius)
      path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
      path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - radius, y: r.maxY), radius: radius)
      path.addLine(to: CGPoint(x: bodyLeft, y: r.maxY))
      path.addArc(tangent1End: CGPoint(x: r.minX, y: r.midY), tangent2End: CGPoint(x: bodyLeft, y: r.minY), radius: 1.5)
      path.closeSubpath()
      cg.addPath(path)
      cg.strokePath()
      // ×：中心在主体中间略偏左
      let cx = (bodyLeft + r.maxX) / 2 - 0.5
      let cy = r.midY
      let arm = r.height * 0.21
      cg.move(to: CGPoint(x: cx - arm, y: cy - arm))
      cg.addLine(to: CGPoint(x: cx + arm, y: cy + arm))
      cg.move(to: CGPoint(x: cx + arm, y: cy - arm))
      cg.addLine(to: CGPoint(x: cx - arm, y: cy + arm))
      cg.strokePath()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  /// 工具栏右侧「∨」收起键盘图标（代码自绘，template 图）：r3 真机约 13.5×7.5pt，线宽约 1.6pt。
  /// 图上方留 1.4pt 透明，居中放进圆钮后 ∨ 比圆心低 0.7pt。
  /// 工具箱头部「‹」：IMG_1425 墨迹约 11×26px（5×12pt），线宽 1.6pt。
  static func chevronLeftImage(width: CGFloat = 6.5, height: CGFloat = 12.5, lineWidth: CGFloat = 1.7) -> UIImage {
    let size = CGSize(width: width + lineWidth * 2, height: height + lineWidth * 2)
    let image = UIGraphicsImageRenderer(size: size).image { _ in
      let path = UIBezierPath()
      path.move(to: CGPoint(x: lineWidth + width, y: lineWidth))
      path.addLine(to: CGPoint(x: lineWidth, y: lineWidth + height / 2))
      path.addLine(to: CGPoint(x: lineWidth + width, y: lineWidth + height))
      path.lineWidth = lineWidth
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      UIColor.black.setStroke()
      path.stroke()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  /// 顶部快捷符号条右端「×」：IMG_1424 墨迹 24px = 11.2pt，线宽约 1.6pt。
  static func closeImage(side: CGFloat = 11.2, lineWidth: CGFloat = 1.6) -> UIImage {
    let size = CGSize(width: side + lineWidth * 2, height: side + lineWidth * 2)
    let image = UIGraphicsImageRenderer(size: size).image { _ in
      let path = UIBezierPath()
      let o = lineWidth
      path.move(to: CGPoint(x: o, y: o)); path.addLine(to: CGPoint(x: o + side, y: o + side))
      path.move(to: CGPoint(x: o + side, y: o)); path.addLine(to: CGPoint(x: o, y: o + side))
      path.lineWidth = lineWidth
      path.lineCapStyle = .round
      UIColor.black.setStroke()
      path.stroke()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  /// 符号页左下蓝色返回键里的「←」：线宽约 2pt、宽约 17pt。
  static func arrowLeftImage(width: CGFloat = 17, height: CGFloat = 13, lineWidth: CGFloat = 2) -> UIImage {
    let size = CGSize(width: width + lineWidth * 2, height: height + lineWidth * 2)
    let image = UIGraphicsImageRenderer(size: size).image { _ in
      let path = UIBezierPath()
      let o = lineWidth, midY = o + height / 2
      path.move(to: CGPoint(x: o + width, y: midY)); path.addLine(to: CGPoint(x: o, y: midY))
      path.move(to: CGPoint(x: o + height / 2, y: o)); path.addLine(to: CGPoint(x: o, y: midY)); path.addLine(to: CGPoint(x: o + height / 2, y: o + height))
      path.lineWidth = lineWidth
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      UIColor.black.setStroke()
      path.stroke()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  static func chevronDownImage(width: CGFloat = 13.5, height: CGFloat = 7.5, lineWidth: CGFloat = 1.6, topPadding: CGFloat = 1.4, pointingUp: Bool = false) -> UIImage {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height + topPadding))
    let image = renderer.image { context in
      let cg = context.cgContext
      cg.setStrokeColor(UIColor.black.cgColor)
      cg.setLineWidth(lineWidth)
      cg.setLineCap(.round)
      cg.setLineJoin(.round)
      let half = lineWidth / 2
      let top = topPadding + half, bottom = topPadding + height - half
      cg.move(to: CGPoint(x: half, y: pointingUp ? bottom : top))
      cg.addLine(to: CGPoint(x: width / 2, y: pointingUp ? top : bottom))
      cg.addLine(to: CGPoint(x: width - half, y: pointingUp ? bottom : top))
      cg.strokePath()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  private static func roundedRectPath(_ r: CGRect, tl: CGFloat, tr: CGFloat, br: CGFloat, bl: CGFloat) -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: r.minX + tl, y: r.minY))
    path.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
    path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + tr), radius: tr)
    path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
    path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - br, y: r.maxY), radius: br)
    path.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
    path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - bl), radius: bl)
    path.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
    path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + tl, y: r.minY), radius: tl)
    path.closeSubpath()
    return path
  }
}
