//
//  DoubaoKeyboardPreview.swift
//
//  设置页里的自绘小键盘预览（3.2.5）：键盘类型页的 26 键 / 9 键缩略图、按键反馈页的按键气泡示意。
//  全部用 Core Graphics 现画，不用任何图片素材。
//

import UIKit

/// 键盘类型页的小键盘缩略图（146×91pt）
final class DoubaoMiniKeyboardView: UIView {
  enum Kind {
    case qwerty
    case nineGrid
  }

  let kind: Kind

  init(kind: Kind) {
    self.kind = kind
    super.init(frame: .zero)
    backgroundColor = .clear
    isOpaque = false
    isUserInteractionEnabled = false
    contentMode = .redraw
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsDisplay()
  }

  private func color(_ c: UIColor) -> UIColor { c.resolvedColor(with: traitCollection) }

  private func drawKey(_ rect: CGRect, _ text: String?, function: Bool = false, fontSize: CGFloat = 7) {
    let path = UIBezierPath(roundedRect: rect, cornerRadius: 2.5)
    color(function ? DoubaoTheme.miniFunctionKey : DoubaoTheme.miniKey).setFill()
    path.fill()
    guard let text, !text.isEmpty else { return }
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let attributes: [NSAttributedString.Key: Any] = [
      .font: UIFont.systemFont(ofSize: fontSize, weight: .regular),
      .foregroundColor: color(DoubaoTheme.miniKeyText),
      .paragraphStyle: style,
    ]
    let size = (text as NSString).size(withAttributes: attributes)
    let textRect = CGRect(x: rect.minX, y: rect.midY - size.height / 2, width: rect.width, height: size.height)
    (text as NSString).draw(in: textRect, withAttributes: attributes)
  }

  override func draw(_ rect: CGRect) {
    let bounds = self.bounds
    color(DoubaoTheme.miniKeyboardBackground).setFill()
    UIBezierPath(roundedRect: bounds, cornerRadius: 6).fill()
    switch kind {
    case .qwerty: drawQwerty(in: bounds)
    case .nineGrid: drawNineGrid(in: bounds)
    }
  }

  private func drawQwerty(in bounds: CGRect) {
    let pad: CGFloat = 4
    let gap: CGFloat = 2.6
    let rows: CGFloat = 4
    let keyHeight = (bounds.height - pad * 2 - gap * (rows - 1)) / rows
    let keyWidth = (bounds.width - pad * 2 - gap * 9) / 10
    let row1 = Array("QWERTYUIOP").map(String.init)
    let row2 = Array("ASDFGHJKL").map(String.init)
    let row3 = Array("ZXCVBNM").map(String.init)
    var y = bounds.minY + pad
    for (i, t) in row1.enumerated() {
      drawKey(CGRect(x: pad + CGFloat(i) * (keyWidth + gap), y: y, width: keyWidth, height: keyHeight), t)
    }
    y += keyHeight + gap
    let row2Start = pad + (keyWidth + gap) / 2
    for (i, t) in row2.enumerated() {
      drawKey(CGRect(x: row2Start + CGFloat(i) * (keyWidth + gap), y: y, width: keyWidth, height: keyHeight), t)
    }
    y += keyHeight + gap
    let sideWidth = keyWidth * 1.35
    drawKey(CGRect(x: pad, y: y, width: sideWidth, height: keyHeight), "⇧", function: true)
    let row3Start = pad + sideWidth + gap * 2.2
    for (i, t) in row3.enumerated() {
      drawKey(CGRect(x: row3Start + CGFloat(i) * (keyWidth + gap), y: y, width: keyWidth, height: keyHeight), t)
    }
    drawKey(CGRect(x: bounds.width - pad - sideWidth, y: y, width: sideWidth, height: keyHeight), "⌫", function: true)
    y += keyHeight + gap
    let numberWidth = keyWidth * 2.2
    let commaWidth = keyWidth
    let switchWidth = keyWidth
    let sendWidth = keyWidth * 2.2
    var x = pad
    drawKey(CGRect(x: x, y: y, width: numberWidth, height: keyHeight), "123", function: true, fontSize: 6)
    x += numberWidth + gap
    drawKey(CGRect(x: x, y: y, width: commaWidth, height: keyHeight), "，")
    x += commaWidth + gap
    let spaceWidth = bounds.width - pad - sendWidth - gap - switchWidth - gap - x
    drawKey(CGRect(x: x, y: y, width: spaceWidth, height: keyHeight), "", function: false)
    x += spaceWidth + gap
    drawKey(CGRect(x: x, y: y, width: switchWidth, height: keyHeight), "中", function: true, fontSize: 6)
    x += switchWidth + gap
    drawKey(CGRect(x: x, y: y, width: sendWidth, height: keyHeight), "发送", function: true, fontSize: 6)
  }

  private func drawNineGrid(in bounds: CGRect) {
    let pad: CGFloat = 4
    let gap: CGFloat = 2.6
    let rows: CGFloat = 4
    let keyHeight = (bounds.height - pad * 2 - gap * (rows - 1)) / rows
    let sideWidth = (bounds.width - pad * 2) * 0.16
    let centerWidth = (bounds.width - pad * 2 - sideWidth * 2 - gap * 4) / 3
    let labels = [["@#", "ABC", "DEF"], ["GHI", "JKL", "MNO"], ["PQRS", "TUV", "WXYZ"]]
    // 左侧符号列
    let leftHeight = keyHeight * 3 + gap * 2
    let left = CGRect(x: pad, y: pad, width: sideWidth, height: leftHeight)
    color(DoubaoTheme.miniFunctionKey).setFill()
    UIBezierPath(roundedRect: left, cornerRadius: 2.5).fill()
    let symbols = ["，", "。", "？", "！"]
    let attributes: [NSAttributedString.Key: Any] = [
      .font: UIFont.systemFont(ofSize: 6),
      .foregroundColor: color(DoubaoTheme.miniKeyText),
    ]
    for (i, s) in symbols.enumerated() {
      let y = left.minY + left.height * (CGFloat(i) + 0.5) / CGFloat(symbols.count) - 4
      (s as NSString).draw(at: CGPoint(x: left.midX - 3, y: y), withAttributes: attributes)
    }
    for row in 0 ..< 3 {
      for col in 0 ..< 3 {
        let x = pad + sideWidth + gap + CGFloat(col) * (centerWidth + gap)
        let y = pad + CGFloat(row) * (keyHeight + gap)
        drawKey(CGRect(x: x, y: y, width: centerWidth, height: keyHeight), labels[row][col], fontSize: 6.5)
      }
    }
    let rightX = bounds.width - pad - sideWidth
    drawKey(CGRect(x: rightX, y: pad, width: sideWidth, height: keyHeight), "⌫", function: true)
    drawKey(CGRect(x: rightX, y: pad + keyHeight + gap, width: sideWidth, height: keyHeight), "换行", function: true, fontSize: 5.5)
    drawKey(CGRect(x: rightX, y: pad + (keyHeight + gap) * 2, width: sideWidth, height: keyHeight * 2 + gap), "发送", function: true, fontSize: 5.5)
    let bottomY = pad + (keyHeight + gap) * 3
    drawKey(CGRect(x: pad, y: bottomY, width: sideWidth, height: keyHeight), "符号", function: true, fontSize: 5.5)
    let numberX = pad + sideWidth + gap
    drawKey(CGRect(x: numberX, y: bottomY, width: centerWidth * 0.55, height: keyHeight), "123", function: true, fontSize: 5.5)
    let spaceX = numberX + centerWidth * 0.55 + gap
    let switchWidth = centerWidth * 0.55
    let spaceWidth = rightX - gap - switchWidth - gap - spaceX
    drawKey(CGRect(x: spaceX, y: bottomY, width: spaceWidth, height: keyHeight), "")
    drawKey(CGRect(x: spaceX + spaceWidth + gap, y: bottomY, width: switchWidth, height: keyHeight), "中", function: true, fontSize: 5.5)
  }
}

/// 按键反馈页「26 键按键气泡」示意：两排灰键，第一排第 6 个键上方弹出放大的「Y」气泡（开关关时不画气泡）
final class DoubaoBubblePreviewView: UIView {
  var showsBubble: Bool { didSet { setNeedsDisplay() } }

  init(showsBubble: Bool) {
    self.showsBubble = showsBubble
    super.init(frame: .zero)
    backgroundColor = .clear
    isOpaque = false
    isUserInteractionEnabled = false
    contentMode = .redraw
    translatesAutoresizingMaskIntoConstraints = false
    heightAnchor.constraint(equalToConstant: 156).isActive = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsDisplay()
  }

  override func draw(_ rect: CGRect) {
    let bounds = self.bounds
    let background = DoubaoTheme.previewBackground.resolvedColor(with: traitCollection)
    let key = DoubaoTheme.previewKey.resolvedColor(with: traitCollection)
    background.setFill()
    UIBezierPath(roundedRect: bounds, cornerRadius: 10).fill()

    // 尺寸按截图：键 30×41pt、间距 4pt、第一排距顶 56pt、第二排距顶 106pt、左右各 20pt
    let gap: CGFloat = 4
    let keyHeight: CGFloat = 41
    let keyWidth = (bounds.width - 40 - gap * 9) / 10
    let row1Y: CGFloat = 56
    let row2Y: CGFloat = 106
    let bubbleIndex = 5
    key.setFill()
    for i in 0 ..< 10 where !(showsBubble && i == bubbleIndex) {
      let r = CGRect(x: 20 + CGFloat(i) * (keyWidth + gap), y: row1Y, width: keyWidth, height: keyHeight)
      UIBezierPath(roundedRect: r, cornerRadius: 5).fill()
    }
    let row2Start = 20 + (keyWidth + gap) / 2
    for i in 0 ..< 9 {
      let r = CGRect(x: row2Start + CGFloat(i) * (keyWidth + gap), y: row2Y, width: keyWidth, height: keyHeight)
      UIBezierPath(roundedRect: r, cornerRadius: 5).fill()
    }

    guard showsBubble else { return }
    // 气泡：上部宽 50pt、高 52pt 的圆角块，向下收窄连到按键
    let keyRect = CGRect(x: 20 + CGFloat(bubbleIndex) * (keyWidth + gap), y: row1Y, width: keyWidth, height: keyHeight)
    let bubbleWidth: CGFloat = 50
    let top: CGFloat = 8
    let headHeight: CGFloat = 46
    let head = CGRect(x: keyRect.midX - bubbleWidth / 2, y: top, width: bubbleWidth, height: headHeight)
    let path = UIBezierPath()
    let r: CGFloat = 8
    path.move(to: CGPoint(x: head.minX, y: head.minY + r))
    path.addQuadCurve(to: CGPoint(x: head.minX + r, y: head.minY), controlPoint: CGPoint(x: head.minX, y: head.minY))
    path.addLine(to: CGPoint(x: head.maxX - r, y: head.minY))
    path.addQuadCurve(to: CGPoint(x: head.maxX, y: head.minY + r), controlPoint: CGPoint(x: head.maxX, y: head.minY))
    path.addLine(to: CGPoint(x: head.maxX, y: head.maxY - 6))
    path.addCurve(to: CGPoint(x: keyRect.maxX, y: keyRect.minY + 10),
                  controlPoint1: CGPoint(x: head.maxX, y: head.maxY + 2),
                  controlPoint2: CGPoint(x: keyRect.maxX, y: keyRect.minY))
    path.addLine(to: CGPoint(x: keyRect.maxX, y: keyRect.maxY - 5))
    path.addQuadCurve(to: CGPoint(x: keyRect.maxX - 5, y: keyRect.maxY), controlPoint: CGPoint(x: keyRect.maxX, y: keyRect.maxY))
    path.addLine(to: CGPoint(x: keyRect.minX + 5, y: keyRect.maxY))
    path.addQuadCurve(to: CGPoint(x: keyRect.minX, y: keyRect.maxY - 5), controlPoint: CGPoint(x: keyRect.minX, y: keyRect.maxY))
    path.addLine(to: CGPoint(x: keyRect.minX, y: keyRect.minY + 10))
    path.addCurve(to: CGPoint(x: head.minX, y: head.maxY - 6),
                  controlPoint1: CGPoint(x: keyRect.minX, y: keyRect.minY),
                  controlPoint2: CGPoint(x: head.minX, y: head.maxY + 2))
    path.close()
    key.setFill()
    path.fill()

    let attributes: [NSAttributedString.Key: Any] = [
      .font: UIFont.systemFont(ofSize: 30, weight: .regular),
      .foregroundColor: DoubaoTheme.title.resolvedColor(with: traitCollection),
    ]
    let text = "Y" as NSString
    let size = text.size(withAttributes: attributes)
    text.draw(at: CGPoint(x: head.midX - size.width / 2, y: head.midY - size.height / 2 + 1), withAttributes: attributes)
  }
}
