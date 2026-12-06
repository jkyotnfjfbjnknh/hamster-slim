//
//  DoubaoFormKit.swift
//
//  轻量表单框架（3.2.5）：ScrollView + StackView 拼页面。
//  组件：分区标题（带图标）、分组标题、卡片、导航行、开关行、单选行、分档滑杆、危险按钮行、说明文字。
//  每次页面出现时整页重建（页面都很短，重建比逐项同步状态简单可靠）。
//

import HamsterUIKit
import UIKit

// MARK: - 页面基类

public class DoubaoFormViewController: NibLessViewController {
  let scrollView = UIScrollView()
  let contentStack = UIStackView()

  /// 卡片左右外边距（按键反馈页 17pt，其余 20pt）
  var horizontalInset: CGFloat { DoubaoTheme.cardInset }
  /// 内容顶部留白（导航栏下）
  var topInset: CGFloat { 2.5 }

  override public func loadView() {
    let root = UIView()
    root.backgroundColor = DoubaoTheme.pageBackground
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.alwaysBounceVertical = true
    scrollView.backgroundColor = .clear
    root.addSubview(scrollView)

    contentStack.axis = .vertical
    contentStack.alignment = .fill
    contentStack.spacing = 0
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(contentStack)

    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
      scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

      contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: topInset),
      contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
      contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: horizontalInset),
      contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -horizontalInset),
    ])
    view = root
  }

  override public func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.backButtonDisplayMode = .minimal
  }

  override public func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    DoubaoTheme.applyMinimalBackButton(to: self)
    reloadContent()
  }

  /// 子类在这里用 add… 方法拼内容
  func buildContent() {}

  func reloadContent() {
    contentStack.arrangedSubviews.forEach {
      contentStack.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    buildContent()
  }

  // MARK: 拼装

  func addSpacer(_ height: CGFloat) {
    let spacer = UIView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.heightAnchor.constraint(equalToConstant: height).isActive = true
    contentStack.addArrangedSubview(spacer)
  }

  func addView(_ view: UIView, spacingAfter: CGFloat = 0) {
    contentStack.addArrangedSubview(view)
    if spacingAfter > 0 { contentStack.setCustomSpacing(spacingAfter, after: view) }
  }

  /// 首页分区标题：小图标 + 18pt 中粗
  func addSectionTitle(_ text: String, symbol: String?, spacingAfter: CGFloat = 14) {
    addView(DoubaoSectionTitleView(text: text, symbol: symbol), spacingAfter: spacingAfter)
  }

  /// 子页分组标题：13.5pt 灰
  func addGroupTitle(_ text: String, spacingAfter: CGFloat = 10) {
    let label = UILabel()
    label.text = text
    label.font = DoubaoTheme.groupTitleFont
    label.textColor = DoubaoTheme.groupTitle
    let wrapper = DoubaoInsetView(content: label, insets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))
    addView(wrapper, spacingAfter: spacingAfter)
  }

  /// 卡片下方的说明文字
  func addFootnote(_ text: String, spacingAfter: CGFloat = 0) {
    let label = UILabel()
    label.numberOfLines = 0
    label.attributedText = DoubaoText.paragraph(text, font: DoubaoTheme.footnoteFont, color: DoubaoTheme.subtitle, lineHeight: 18)
    let wrapper = DoubaoInsetView(content: label, insets: UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2))
    addView(wrapper, spacingAfter: spacingAfter)
  }

  /// 一张卡片，里面竖排若干行
  @discardableResult
  func addCard(_ rows: [UIView], separators: Bool = false, spacingAfter: CGFloat = DoubaoTheme.cardSpacing) -> DoubaoCardView {
    let card = DoubaoCardView(rows: rows, separators: separators)
    addView(card, spacingAfter: spacingAfter)
    return card
  }

  /// 首页式单行导航卡片（每行一张卡）
  func addNavigationCards(_ rows: [DoubaoNavigationRow], spacingAfter last: CGFloat) {
    for (index, row) in rows.enumerated() {
      addCard([row], spacingAfter: index == rows.count - 1 ? last : DoubaoTheme.cardSpacing)
    }
  }

  func push(_ viewController: UIViewController) {
    navigationController?.pushViewController(viewController, animated: true)
  }

  /// 有改动时重新部署 RIME（模糊拼音、整句模型等）
  func redeployRime() {
    Task { @MainActor in
      await HamsterAppDependencyContainer.shared.rimeViewModel.rimeDeploy()
    }
  }
}

// MARK: - 文本工具

enum DoubaoText {
  static func paragraph(_ text: String, font: UIFont, color: UIColor, lineHeight: CGFloat) -> NSAttributedString {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = lineHeight
    style.maximumLineHeight = lineHeight
    style.lineBreakMode = .byWordWrapping
    let offset = (lineHeight - font.lineHeight) / 4
    return NSAttributedString(string: text, attributes: [
      .font: font,
      .foregroundColor: color,
      .paragraphStyle: style,
      .baselineOffset: offset,
    ])
  }
}

// MARK: - 基础视图

/// 把内容按边距包起来
final class DoubaoInsetView: UIView {
  init(content: UIView, insets: UIEdgeInsets) {
    super.init(frame: .zero)
    content.translatesAutoresizingMaskIntoConstraints = false
    addSubview(content)
    NSLayoutConstraint.activate([
      content.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
      content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
      content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
      content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 首页分区标题
final class DoubaoSectionTitleView: UIView {
  init(text: String, symbol: String?) {
    super.init(frame: .zero)
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    if let symbol, let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)) {
      let icon = UIImageView(image: image)
      icon.tintColor = DoubaoTheme.sectionTitle
      icon.contentMode = .center
      icon.translatesAutoresizingMaskIntoConstraints = false
      icon.widthAnchor.constraint(equalToConstant: 19).isActive = true
      stack.addArrangedSubview(icon)
    }
    let label = UILabel()
    label.text = text
    label.font = DoubaoTheme.sectionTitleFont
    label.textColor = DoubaoTheme.sectionTitle
    stack.addArrangedSubview(label)
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
      heightAnchor.constraint(equalToConstant: 24),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 圆角卡片
final class DoubaoCardView: UIView {
  let stack = UIStackView()

  init(rows: [UIView], separators: Bool) {
    super.init(frame: .zero)
    backgroundColor = DoubaoTheme.card
    layer.cornerRadius = DoubaoTheme.cardRadius
    layer.cornerCurve = .continuous
    clipsToBounds = true
    stack.axis = .vertical
    stack.alignment = .fill
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
    for (index, row) in rows.enumerated() {
      if separators, index > 0 {
        stack.addArrangedSubview(DoubaoSeparator())
      }
      stack.addArrangedSubview(row)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 卡片内分隔线（左右各缩进 20pt）
final class DoubaoSeparator: UIView {
  init() {
    super.init(frame: .zero)
    let line = UIView()
    line.backgroundColor = DoubaoTheme.separator
    line.translatesAutoresizingMaskIntoConstraints = false
    addSubview(line)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 1),
      line.topAnchor.constraint(equalTo: topAnchor),
      line.bottomAnchor.constraint(equalTo: bottomAnchor),
      line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - 可按的行

/// 可按下的行基类：按下变色，松开触发 action
class DoubaoPressableRow: UIControl {
  var action: (() -> Void)?

  init(action: (() -> Void)?) {
    self.action = action
    super.init(frame: .zero)
    backgroundColor = .clear
    addTarget(self, action: #selector(handleTap), for: .touchUpInside)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isHighlighted: Bool {
    didSet {
      guard action != nil else { return }
      backgroundColor = isHighlighted ? DoubaoTheme.cardPressed : .clear
    }
  }

  @objc private func handleTap() {
    action?()
  }
}

/// 标题 + 副标题的竖排文字
@MainActor
private func makeTitleStack(title: String, subtitle: String?, titleColor: UIColor = DoubaoTheme.title) -> UIStackView {
  let titleLabel = UILabel()
  titleLabel.text = title
  titleLabel.font = DoubaoTheme.rowTitleFont
  titleLabel.textColor = titleColor
  titleLabel.numberOfLines = 0
  let stack = UIStackView(arrangedSubviews: [titleLabel])
  stack.axis = .vertical
  stack.alignment = .leading
  stack.spacing = 5
  stack.isUserInteractionEnabled = false
  if let subtitle, !subtitle.isEmpty {
    let subtitleLabel = UILabel()
    subtitleLabel.numberOfLines = 0
    subtitleLabel.attributedText = DoubaoText.paragraph(subtitle, font: DoubaoTheme.rowSubtitleFont, color: DoubaoTheme.subtitle, lineHeight: 18)
    stack.addArrangedSubview(subtitleLabel)
  }
  return stack
}

/// 导航行：标题、可选副标题、可选右侧值、右箭头
final class DoubaoNavigationRow: DoubaoPressableRow {
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  init(title: String, subtitle: String? = nil, value: String? = nil, showsChevron: Bool = true, titleColor: UIColor = DoubaoTheme.title, action: (() -> Void)?) {
    super.init(action: action)
    let hasSubtitle = !(subtitle ?? "").isEmpty
    let texts = makeTitleStack(title: title, subtitle: subtitle, titleColor: titleColor)
    texts.translatesAutoresizingMaskIntoConstraints = false
    addSubview(texts)

    let right = UIStackView()
    right.axis = .horizontal
    right.alignment = .center
    right.spacing = 6
    right.isUserInteractionEnabled = false
    right.translatesAutoresizingMaskIntoConstraints = false
    if let value, !value.isEmpty {
      let valueLabel = UILabel()
      valueLabel.text = value
      valueLabel.font = UIFont.systemFont(ofSize: 15)
      valueLabel.textColor = DoubaoTheme.subtitle
      right.addArrangedSubview(valueLabel)
    }
    if showsChevron {
      let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)))
      chevron.tintColor = DoubaoTheme.arrow
      right.addArrangedSubview(chevron)
    }
    right.setContentCompressionResistancePriority(.required, for: .horizontal)
    right.setContentHuggingPriority(.required, for: .horizontal)
    addSubview(right)

    let vertical: CGFloat = hasSubtitle ? 14 : 20
    NSLayoutConstraint.activate([
      texts.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
      texts.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
      texts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DoubaoTheme.cardPadding + 1),
      texts.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -12),
      right.centerYAnchor.constraint(equalTo: centerYAnchor),
      right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
    ])
  }
}

/// 开关行：标题、可选副标题、右侧开关（开关居中于整行）
final class DoubaoSwitchRow: UIView {
  let toggle = UISwitch()
  private let handler: (Bool) -> Void

  init(title: String, subtitle: String? = nil, isOn: Bool, isEnabled: Bool = true, compact: Bool = false, handler: @escaping (Bool) -> Void) {
    self.handler = handler
    super.init(frame: .zero)
    let texts = makeTitleStack(title: title, subtitle: subtitle)
    texts.translatesAutoresizingMaskIntoConstraints = false
    addSubview(texts)
    toggle.isOn = isOn
    toggle.isEnabled = isEnabled
    toggle.onTintColor = DoubaoTheme.accent
    toggle.translatesAutoresizingMaskIntoConstraints = false
    toggle.addTarget(self, action: #selector(changed), for: .valueChanged)
    addSubview(toggle)
    let hasSubtitle = !(subtitle ?? "").isEmpty
    let vertical: CGFloat = compact ? 14 : (hasSubtitle ? 15 : 20)
    NSLayoutConstraint.activate([
      texts.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
      texts.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
      texts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DoubaoTheme.cardPadding + 1),
      texts.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -10),
      toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
      toggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -17),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func changed() {
    handler(toggle.isOn)
  }
}

/// 单选圈：选中=蓝色实心环（中间透出卡片色），未选中=灰色细圈
final class DoubaoRadioView: UIView {
  var isSelected: Bool { didSet { setNeedsDisplay() } }

  init(isSelected: Bool, size: CGFloat = 21) {
    self.isSelected = isSelected
    super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
    backgroundColor = .clear
    isOpaque = false
    isUserInteractionEnabled = false
    translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: size),
      heightAnchor.constraint(equalToConstant: size),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func draw(_ rect: CGRect) {
    let bounds = self.bounds
    if isSelected {
      let outer = UIBezierPath(ovalIn: bounds)
      let holeSize = bounds.width * 0.42
      let hole = UIBezierPath(ovalIn: CGRect(x: bounds.midX - holeSize / 2, y: bounds.midY - holeSize / 2, width: holeSize, height: holeSize))
      outer.append(hole.reversing())
      DoubaoTheme.accent.resolvedColor(with: traitCollection).setFill()
      outer.fill()
    } else {
      let lineWidth: CGFloat = 1.5
      let path = UIBezierPath(ovalIn: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
      path.lineWidth = lineWidth
      DoubaoTheme.radioOff.resolvedColor(with: traitCollection).setStroke()
      path.stroke()
    }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsDisplay()
  }
}

/// 单选行：标题、可选说明、右侧单选圈
final class DoubaoRadioRow: DoubaoPressableRow {
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  init(title: String, detail: String? = nil, isSelected: Bool, action: (() -> Void)?) {
    super.init(action: action)
    let texts = makeTitleStack(title: title, subtitle: detail)
    texts.translatesAutoresizingMaskIntoConstraints = false
    addSubview(texts)
    let radio = DoubaoRadioView(isSelected: isSelected)
    addSubview(radio)
    let hasDetail = !(detail ?? "").isEmpty
    let vertical: CGFloat = hasDetail ? 18 : 13
    NSLayoutConstraint.activate([
      texts.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
      texts.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
      texts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DoubaoTheme.cardPadding + 1),
      texts.trailingAnchor.constraint(lessThanOrEqualTo: radio.leadingAnchor, constant: -16),
      radio.centerYAnchor.constraint(equalTo: centerYAnchor),
      radio.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -17),
    ])
  }
}

/// 危险操作行：左标题，右侧红色「🗑 清空」
final class DoubaoDangerRow: DoubaoPressableRow {
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  init(title: String, actionTitle: String, symbol: String = "trash", action: (() -> Void)?) {
    super.init(action: action)
    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = DoubaoTheme.rowTitleFont
    titleLabel.textColor = DoubaoTheme.title
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(titleLabel)

    let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular)))
    icon.tintColor = DoubaoTheme.danger
    let actionLabel = UILabel()
    actionLabel.text = actionTitle
    actionLabel.font = UIFont.systemFont(ofSize: 14)
    actionLabel.textColor = DoubaoTheme.danger
    let right = UIStackView(arrangedSubviews: [icon, actionLabel])
    right.axis = .horizontal
    right.alignment = .center
    right.spacing = 4
    right.isUserInteractionEnabled = false
    right.translatesAutoresizingMaskIntoConstraints = false
    addSubview(right)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 54),
      titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DoubaoTheme.cardPadding + 1),
      right.centerYAnchor.constraint(equalTo: centerYAnchor),
      right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
    ])
  }
}

/// 卡片内说明文字（左右按卡片内边距）
final class DoubaoCardText: UIView {
  init(_ text: String, top: CGFloat = 0, bottom: CGFloat = 16, color: UIColor = DoubaoTheme.subtitle) {
    super.init(frame: .zero)
    let label = UILabel()
    label.numberOfLines = 0
    label.attributedText = DoubaoText.paragraph(text, font: DoubaoTheme.footnoteFont, color: color, lineHeight: 18)
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: topAnchor, constant: top),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottom),
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DoubaoTheme.cardPadding),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DoubaoTheme.cardPadding),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 卡片内留白
final class DoubaoCardSpacer: UIView {
  init(_ height: CGFloat) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    heightAnchor.constraint(equalToConstant: height).isActive = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 卡片内标题行：左标题，右侧可选开关或值文字（豆包「振动强度」「按键响应速度」卡片的头）
final class DoubaoCardHeaderRow: UIView {
  let toggle = UISwitch()
  private let handler: ((Bool) -> Void)?

  init(title: String, value: String? = nil, isOn: Bool? = nil, handler: ((Bool) -> Void)? = nil) {
    self.handler = handler
    super.init(frame: .zero)
    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = DoubaoTheme.rowTitleFont
    titleLabel.textColor = DoubaoTheme.title
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(titleLabel)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 48),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DoubaoTheme.cardPadding),
      titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 14),
    ])
    if let isOn {
      toggle.isOn = isOn
      toggle.onTintColor = DoubaoTheme.accent
      toggle.translatesAutoresizingMaskIntoConstraints = false
      toggle.addTarget(self, action: #selector(changed), for: .valueChanged)
      addSubview(toggle)
      NSLayoutConstraint.activate([
        toggle.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        toggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DoubaoTheme.cardPadding),
      ])
    } else if let value {
      let valueLabel = UILabel()
      valueLabel.text = value
      valueLabel.font = UIFont.systemFont(ofSize: 15)
      valueLabel.textColor = DoubaoTheme.subtitle
      valueLabel.translatesAutoresizingMaskIntoConstraints = false
      addSubview(valueLabel)
      NSLayoutConstraint.activate([
        valueLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DoubaoTheme.cardPadding),
      ])
      self.valueLabel = valueLabel
    }
  }

  private(set) var valueLabel: UILabel?

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func changed() {
    handler?(toggle.isOn)
  }
}

// MARK: - 分档滑杆

/// 豆包式分档滑杆：4.5pt 圆轨道、蓝色填充、37×23 白色胶囊拇指；刻度点与刻度文字在轨道下方。
/// 刻度两端各缩进 17pt（与截图一致）。拖动时吸附到最近一档，松手才回调（拖动中也回调 onChanging）。
final class DoubaoStepSlider: UIControl {
  let stops: Int
  private let labels: [String]
  private(set) var index: Int
  var onChanged: ((Int) -> Void)?
  var onChanging: ((Int) -> Void)?

  private let track = UIView()
  private let fill = UIView()
  private let thumb = UIView()
  private var dots: [UIView] = []
  private var tickLabels: [UILabel] = []

  private let trackHeight: CGFloat = 4.5
  private let thumbSize = CGSize(width: 37, height: 23)
  private let stopInset: CGFloat = 17
  /// 轨道中心距本视图顶部
  private let trackCenterY: CGFloat = 16

  init(stops: Int, index: Int, labels: [String] = []) {
    self.stops = max(stops, 2)
    self.labels = labels
    self.index = min(max(index, 0), max(stops, 2) - 1)
    super.init(frame: .zero)
    track.backgroundColor = DoubaoTheme.sliderTrack
    track.layer.cornerRadius = trackHeight / 2
    track.isUserInteractionEnabled = false
    addSubview(track)
    fill.backgroundColor = DoubaoTheme.sliderFill
    fill.layer.cornerRadius = trackHeight / 2
    fill.isUserInteractionEnabled = false
    addSubview(fill)
    if !labels.isEmpty {
      for i in 0 ..< self.stops {
        let dot = UIView()
        dot.backgroundColor = DoubaoTheme.tickDot
        dot.layer.cornerRadius = 1.25
        dot.isUserInteractionEnabled = false
        addSubview(dot)
        dots.append(dot)
        let label = UILabel()
        label.text = i < labels.count ? labels[i] : ""
        label.font = DoubaoTheme.tickFont
        label.textColor = DoubaoTheme.tickText
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        addSubview(label)
        tickLabels.append(label)
      }
    }
    thumb.backgroundColor = .white
    thumb.layer.cornerRadius = thumbSize.height / 2
    thumb.layer.shadowColor = UIColor.black.cgColor
    thumb.layer.shadowOpacity = 0.18
    thumb.layer.shadowRadius = 3
    thumb.layer.shadowOffset = CGSize(width: 0, height: 1)
    thumb.isUserInteractionEnabled = false
    addSubview(thumb)

    translatesAutoresizingMaskIntoConstraints = false
    heightAnchor.constraint(equalToConstant: labels.isEmpty ? 32 : 58).isActive = true

    addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:))))
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func stopX(_ i: Int) -> CGFloat {
    let start = stopInset
    let end = bounds.width - stopInset
    return start + (end - start) * CGFloat(i) / CGFloat(stops - 1)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    track.frame = CGRect(x: 0, y: trackCenterY - trackHeight / 2, width: bounds.width, height: trackHeight)
    let x = stopX(index)
    fill.frame = CGRect(x: 0, y: track.frame.minY, width: x, height: trackHeight)
    thumb.frame = CGRect(x: x - thumbSize.width / 2, y: trackCenterY - thumbSize.height / 2, width: thumbSize.width, height: thumbSize.height)
    thumb.layer.shadowPath = UIBezierPath(roundedRect: thumb.bounds, cornerRadius: thumbSize.height / 2).cgPath
    thumb.layer.borderWidth = 0.5
    thumb.layer.borderColor = DoubaoTheme.thumbBorder.resolvedColor(with: traitCollection).cgColor
    for (i, dot) in dots.enumerated() {
      dot.frame = CGRect(x: stopX(i) - 1.25, y: trackCenterY + 8, width: 2.5, height: 2.5)
    }
    for (i, label) in tickLabels.enumerated() {
      label.sizeToFit()
      var w = max(label.bounds.width, 30)
      w = min(w, 80)
      label.frame = CGRect(x: stopX(i) - w / 2, y: trackCenterY + 16, width: w, height: 18)
    }
  }

  private func nearestIndex(for x: CGFloat) -> Int {
    guard bounds.width > stopInset * 2 else { return index }
    let ratio = (x - stopInset) / (bounds.width - stopInset * 2)
    return min(max(Int((ratio * CGFloat(stops - 1)).rounded()), 0), stops - 1)
  }

  func setIndex(_ newIndex: Int, animated: Bool) {
    let clamped = min(max(newIndex, 0), stops - 1)
    guard clamped != index else { return }
    index = clamped
    if animated {
      UIView.animate(withDuration: 0.15) { self.layoutSubviews() }
    } else {
      setNeedsLayout()
    }
  }

  @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
    let newIndex = nearestIndex(for: gesture.location(in: self).x)
    if newIndex != index {
      setIndex(newIndex, animated: true)
      UISelectionFeedbackGenerator().selectionChanged()
      onChanging?(index)
    }
    if gesture.state == .ended || gesture.state == .cancelled {
      onChanged?(index)
      sendActions(for: .valueChanged)
    }
  }

  @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
    let newIndex = nearestIndex(for: gesture.location(in: self).x)
    guard newIndex != index else { return }
    setIndex(newIndex, animated: true)
    onChanging?(index)
    onChanged?(index)
    sendActions(for: .valueChanged)
  }
}

/// 滑杆放进卡片里的包装（左右按卡片内边距）
final class DoubaoSliderRow: UIView {
  let slider: DoubaoStepSlider

  init(slider: DoubaoStepSlider, top: CGFloat = 4, bottom: CGFloat = 14) {
    self.slider = slider
    super.init(frame: .zero)
    addSubview(slider)
    NSLayoutConstraint.activate([
      slider.topAnchor.constraint(equalTo: topAnchor, constant: top),
      slider.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottom),
      slider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DoubaoTheme.cardPadding),
      slider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DoubaoTheme.cardPadding),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
