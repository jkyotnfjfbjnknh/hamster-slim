//
//  DoubaoLongPressCallout.swift
//
//  豆包风格长按弹泡（伊森同机真机 IMG_1428「，。」键 / IMG_1429 字母 U）：
//  灰色弹泡主体浮在按键上方，用与按键同宽的「柄」连到按键底部，整体是一块；
//  选项横排，当前选中项是实心蓝色圆角块（白字）；按住左右滑动换选中，松手上屏选中项。
//  · 字母键：大写 | 小写（默认选中大写）。
//  · ，。键：换行 | 。| ，（默认选中「。」；英文键盘为 换行 | . | ,）。
//  几何见 DoubaoLayerMetrics（主体高 53.7pt、离按键顶 6pt、选项格高 41.5pt…）。
//

import UIKit

final class DoubaoLongPressCallout: UIView {
  struct Option {
    let title: String
    let isWide: Bool
  }

  /// bubble：26 键带「柄」的弹泡；strip：九宫格长按（3.2.7，IMG_1434/1435）——无柄的白色横条，
  /// 以按键中心居中、夹在键盘左右边内，底边离按键顶 5.1pt。
  enum Style { case bubble, strip }

  let options: [Option]
  private(set) var selectedIndex: Int
  private let dark: Bool
  private let style: Style
  private let shape = CAShapeLayer()
  private let selection = UIView()
  private var labels: [UILabel] = []
  private var cellFrames: [CGRect] = []

  init(options: [Option], selectedIndex: Int, dark: Bool, style: Style = .bubble) {
    self.options = options
    self.selectedIndex = selectedIndex
    self.dark = dark
    self.style = style
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    layer.addSublayer(shape)
    shape.fillColor = DoubaoLayerMetrics.calloutBackground(dark: dark).cgColor
    if !dark {
      shape.shadowColor = UIColor.black.cgColor
      shape.shadowOpacity = 0.18
      shape.shadowRadius = 3
      shape.shadowOffset = CGSize(width: 0, height: 1)
    }
    selection.backgroundColor = DoubaoStyle.returnBlue
    addSubview(selection)
    for option in options {
      let label = UILabel()
      label.text = option.title
      label.textAlignment = .center
      label.font = UIFont.systemFont(ofSize: style == .strip ? DoubaoLayerMetrics.stripFontSize : (option.isWide || option.title.count > 1 ? DoubaoLayerMetrics.calloutWordFontSize : DoubaoLayerMetrics.calloutLetterFontSize))
      addSubview(label)
      labels.append(label)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// 按按键可见框（在宿主视图坐标里）摆放；k = 屏宽/440，vs = 竖向缩放。
  func place(keyFrame: CGRect, cornerRadius: CGFloat, in container: CGRect, k: CGFloat, vs: CGFloat) {
    if style == .strip {
      placeStrip(keyFrame: keyFrame, in: container, k: k, vs: vs)
      return
    }
    let padding = DoubaoLayerMetrics.calloutPadding * k
    let spacing = DoubaoLayerMetrics.calloutSpacing * k
    let isLetterCallout = options.allSatisfy { $0.title.count == 1 && ($0.title.first?.isLetter ?? false) }
    let single = isLetterCallout ? keyFrame.width : min(keyFrame.width, DoubaoLayerMetrics.calloutSymbolCellWidth * k)
    let widths = options.map { $0.isWide ? DoubaoLayerMetrics.calloutWideCellWidth * k : single }
    let bodyWidth = padding * 2 + widths.reduce(0, +) + spacing * CGFloat(max(0, widths.count - 1))
    let bodyHeight = DoubaoLayerMetrics.calloutBodyHeight * vs
    let bodyBottom = keyFrame.minY - DoubaoLayerMetrics.calloutBodyGap * vs
    // 默认选中格的中心对准按键中心（字母键再左移一个格间距，IMG_1429），再夹在键盘范围内。
    var offsetToSelected = padding
    for i in 0 ..< selectedIndex { offsetToSelected += widths[i] + spacing }
    offsetToSelected += widths[selectedIndex] / 2
    var bodyX = keyFrame.midX - offsetToSelected - (isLetterCallout ? DoubaoLayerMetrics.calloutLetterShift * k : 0)
    bodyX = min(max(bodyX, container.minX + 2), container.maxX - 2 - bodyWidth)
    let body = CGRect(x: bodyX, y: bodyBottom - bodyHeight, width: bodyWidth, height: bodyHeight)
    let total = body.union(keyFrame)
    frame = total

    let localBody = body.offsetBy(dx: -total.minX, dy: -total.minY)
    let localKey = keyFrame.offsetBy(dx: -total.minX, dy: -total.minY)
    let path = UIBezierPath(roundedRect: localBody, cornerRadius: cornerRadius)
    let stem = CGRect(x: localKey.minX, y: localBody.midY, width: localKey.width, height: localKey.maxY - localBody.midY)
    path.append(UIBezierPath(roundedRect: stem, byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: cornerRadius, height: cornerRadius)))
    shape.path = path.cgPath
    shape.frame = bounds

    let cellHeight = DoubaoLayerMetrics.calloutCellHeight * vs
    var x = localBody.minX + padding
    cellFrames = widths.map { width in
      defer { x += width + spacing }
      return CGRect(x: x, y: localBody.midY - cellHeight / 2, width: width, height: cellHeight)
    }
    for (label, cell) in zip(labels, cellFrames) {
      label.frame = cell.offsetBy(dx: DoubaoLayerMetrics.inkCenteringOffset(for: label.text ?? "", size: label.font.pointSize), dy: 0)
    }
    selection.layer.cornerRadius = DoubaoLayerMetrics.calloutCellCornerRadius * k
    updateSelection()
  }

  /// 九宫格横条（IMG_1434 WXYZ：w x y z W X Y Z 9；IMG_1435 @#：/ - _ @ # . 1）。
  /// 943px 宽图量得：条高 111px、格距 59.5px、格宽 59px、格高 77px、左右内边距约 20px、离屏边 ≥9px、底边离按键顶 11px。
  private func placeStrip(keyFrame: CGRect, in container: CGRect, k: CGFloat, vs: CGFloat) {
    let padding = DoubaoLayerMetrics.stripPadding * k
    let pitch = DoubaoLayerMetrics.stripCellPitch * k
    let cellWidth = DoubaoLayerMetrics.stripCellWidth * k
    let bodyWidth = padding * 2 + pitch * CGFloat(options.count)
    let bodyHeight = DoubaoLayerMetrics.stripHeight * vs
    let margin = DoubaoLayerMetrics.stripScreenMargin * k
    var bodyX = keyFrame.midX - bodyWidth / 2
    bodyX = min(max(bodyX, container.minX + margin), container.maxX - margin - bodyWidth)
    let body = CGRect(x: bodyX, y: keyFrame.minY - DoubaoLayerMetrics.stripGap * vs - bodyHeight, width: bodyWidth, height: bodyHeight)
    frame = body
    let local = CGRect(origin: .zero, size: body.size)
    shape.path = UIBezierPath(roundedRect: local, cornerRadius: DoubaoLayerMetrics.stripCornerRadius * k).cgPath
    shape.frame = bounds
    if dark { shape.fillColor = DoubaoLayerMetrics.stripBackground(dark: true).cgColor }
    let cellHeight = DoubaoLayerMetrics.stripCellHeight * vs
    cellFrames = (0 ..< options.count).map { i in
      CGRect(x: padding + pitch * CGFloat(i) + (pitch - cellWidth) / 2, y: (bodyHeight - cellHeight) / 2, width: cellWidth, height: cellHeight)
    }
    for (label, cell) in zip(labels, cellFrames) {
      label.frame = cell.offsetBy(dx: DoubaoLayerMetrics.inkCenteringOffset(for: label.text ?? "", size: label.font.pointSize), dy: 0)
    }
    selection.layer.cornerRadius = DoubaoLayerMetrics.calloutCellCornerRadius * k
    updateSelection()
  }

  /// 按住滑动：point 在本视图坐标里。
  func updateSelection(at point: CGPoint) {
    guard !cellFrames.isEmpty else { return }
    var best = selectedIndex, bestDistance = CGFloat.greatestFiniteMagnitude
    for (index, cell) in cellFrames.enumerated() {
      let distance = point.x < cell.minX ? cell.minX - point.x : (point.x > cell.maxX ? point.x - cell.maxX : 0)
      if distance < bestDistance { bestDistance = distance; best = index }
    }
    guard best != selectedIndex else { return }
    selectedIndex = best
    updateSelection()
  }

  private func updateSelection() {
    guard selectedIndex < cellFrames.count else { return }
    selection.frame = cellFrames[selectedIndex]
    for (index, label) in labels.enumerated() {
      label.textColor = index == selectedIndex ? .white : DoubaoStyle.keyForeground(dark: dark)
    }
  }
}
