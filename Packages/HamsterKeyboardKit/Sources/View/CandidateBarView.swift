//
//  CandidateWordsView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import HamsterUIKit
import UIKit

/**
 候选栏视图
 */
public class CandidateBarView: NibLessView {
  /// 候选区状态
  public enum State {
    /// 展开
    case expand
    /// 收起
    case collapse

    func isCollapse() -> Bool {
      return self == .collapse
    }
  }

  private var style: CandidateBarStyle
  private var actionHandler: KeyboardActionHandler
  private var keyboardContext: KeyboardContext
  private var rimeContext: RimeContext
  private var userInterfaceStyle: UIUserInterfaceStyle
  private var activeLayoutConstraints: [NSLayoutConstraint] = []
  private var subscriptions = Set<AnyCancellable>()

  /// 拼音行左边距。系统键盘的拼音行左边距未核实，12pt 是初值，
  /// 待真机对比后按实测值再调（只改这一处）。
  static let phoneticLeadingMargin: CGFloat = 12

  /// 液态玻璃竖屏：拼音行与候选区之间的留空（拼音下方垫高，横向分割线居中于此）。
  /// 10pt 与工具栏 +17、行高 53 一起构成总高 −2 的方程；非该路径下不参与布局。
  static let liquidGlassDividerGap: CGFloat = 10

  /// 液态玻璃竖屏：拼音行下方的留空容器（非该路径不加入视图树）。
  private lazy var phoneticBottomGap: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .clear
    view.isUserInteractionEnabled = false
    return view
  }()

  /// 液态玻璃竖屏：拼音与候选之间的横向分割线，颜色用系统 separator 随深浅色取色。
  private lazy var liquidGlassDivider: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.isUserInteractionEnabled = false
    view.backgroundColor = .separator
    view.isHidden = true
    return view
  }()

  /// 液态玻璃竖屏候选栏布局（豆包风格与液态玻璃互斥，此路径天然不含豆包）。
  /// 字母布局英文联想没有拼音预编辑行，不占拼音行与下方 10pt 留空，
  /// 候选 cell 直接用满候选栏高度。
  var usesLiquidGlassDividerLayout: Bool {
    keyboardContext.isLiquidGlassEnabled
      && keyboardContext.deviceType == .phone
      && !keyboardContext.isKeyboardFloating
      && keyboardContext.interfaceOrientation.isPortrait
      && !keyboardContext.enableEmbeddedInputMode
      && keyboardContext.swipePaging
      && !keyboardContext.keyboardType.isAlphabetic
  }

  /// 同步刷新分割线显隐；复用 layoutSubviews 中已有的分割线判断，不新增条件。
  /// 候选栏已在场时打字只改拼音文字与候选数据、bounds 不变，不触发 layoutSubviews，
  /// 分割线会停留在隐藏（有预测词时打字即此情形），故由工具栏在翻面裁决后同步调用。
  func refreshLiquidGlassDivider() {
    setNeedsLayout()
    layoutIfNeeded()
  }

  /// 分割线显隐单点判定：竖屏 + 组字中 + 有候选 + 收起态才显示。
  var shouldShowLiquidGlassDivider: Bool {
    usesLiquidGlassDividerLayout
      && keyboardContext.candidatesViewState.isCollapse()
      && !(phoneticLabel.text ?? "").isEmpty
      && !rimeContext.suggestions.isEmpty
  }

  /// 拼音Label
  lazy var phoneticLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.textAlignment = .left
    label.numberOfLines = 1
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.5
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 划动分页的候选文字区域
  lazy var candidatesArea: CandidateWordsCollectionView = {
    let view = CandidateWordsCollectionView(
      style: style,
      keyboardContext: keyboardContext,
      actionHandler: actionHandler,
      rimeContext: rimeContext)
    view.backgroundColor = .clear
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 手动分页的候选文字区域
  lazy var candidatesPagingArea: CandidatesPagingCollectionView = {
    let view = CandidatesPagingCollectionView(
      style: style,
      keyboardContext: keyboardContext,
      actionHandler: actionHandler,
      rimeContext: rimeContext)
    view.backgroundColor = .clear
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 状态图片视图
  lazy var stateImageView: UIImageView = {
    let view = UIImageView(frame: .zero)
    view.contentMode = .center
    view.translatesAutoresizingMaskIntoConstraints = false
    view.image = stateImage(.collapse)
    return view
  }()

  /// 竖线
  lazy var verticalLine: UIView = {
    let view = UIView(frame: .zero)
    view.backgroundColor = .secondarySystemFill
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 候选区展开或收起控制按钮
  lazy var controlStateView: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .clear
    view.addSubview(stateImageView)
    view.addSubview(verticalLine)

    NSLayoutConstraint.activate([
      verticalLine.topAnchor.constraint(equalTo: view.topAnchor, constant: 3),
      view.bottomAnchor.constraint(equalTo: verticalLine.bottomAnchor, constant: 3),
      view.leadingAnchor.constraint(equalTo: verticalLine.leadingAnchor),
      verticalLine.widthAnchor.constraint(equalToConstant: 1),

      stateImageView.leadingAnchor.constraint(equalTo: verticalLine.trailingAnchor),
      stateImageView.topAnchor.constraint(equalTo: view.topAnchor),
      stateImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      stateImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
    ])

    // 添加状态控制
    view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(changeState)))
    return view
  }()

  /// 豆包风格候选栏（iPhone 非浮动、横向划动候选模式）：右侧「×」清空输入，再右是展开更多候选。
  private var isDoubaoCandidateBar: Bool {
    keyboardContext.isDoubaoStyleEnabled && keyboardContext.deviceType == .phone && !keyboardContext.isKeyboardFloating && keyboardContext.swipePaging
  }

  /// 豆包风格候选栏（r4 真机几何，见 DoubaoCandidateMetrics）：非内嵌模式才用，内嵌模式沿用旧布局。
  private var usesDoubaoLayout: Bool {
    isDoubaoCandidateBar && !keyboardContext.enableEmbeddedInputMode
  }

  /// 豆包风格：候选区与「∨」之间的细竖线（r4 真机 x≈832px）。
  lazy var doubaoSeparator: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.isUserInteractionEnabled = false
    return view
  }()

  /// 豆包风格几何约束：屏幕方向 / 工具栏高度变化时在 layoutSubviews 里按当前尺寸更新常量。
  private var doubaoPreeditLeading: NSLayoutConstraint?
  private var doubaoPreeditBaseline: NSLayoutConstraint?
  private var doubaoCandidatesTop: NSLayoutConstraint?
  private var doubaoCandidatesLeading: NSLayoutConstraint?
  private var doubaoSeparatorCenterX: NSLayoutConstraint?
  private var doubaoSeparatorCenterY: NSLayoutConstraint?
  private var doubaoSeparatorHeight: NSLayoutConstraint?
  private var doubaoChevronCenterX: NSLayoutConstraint?
  private var doubaoChevronCenterY: NSLayoutConstraint?

  /// 横向等比系数（竖屏屏宽 / 440）与竖向等比系数（横屏工具栏变矮时再压缩）。
  private var doubaoHorizontalScale: CGFloat { keyboardContext.doubaoPortraitWidth / 440 }
  private var doubaoVerticalScale: CGFloat {
    DoubaoCandidateMetrics.verticalScale(toolbarHeight: keyboardContext.heightOfToolbar, portraitWidth: keyboardContext.doubaoPortraitWidth)
  }

  private func updateDoubaoConstraints() {
    guard usesDoubaoLayout else { return }
    let h = doubaoHorizontalScale, v = doubaoVerticalScale
    typealias M = DoubaoCandidateMetrics
    doubaoPreeditLeading?.constant = M.preeditLeading * h
    doubaoPreeditBaseline?.constant = M.preeditBaseline * v
    doubaoCandidatesTop?.constant = M.cellTop * v
    doubaoCandidatesLeading?.constant = M.leading * h
    doubaoSeparatorCenterX?.constant = -M.separatorTrailing * h
    doubaoSeparatorCenterY?.constant = M.separatorCenterY * v
    doubaoSeparatorHeight?.constant = M.separatorHeight * v
    // stateImageView 在 controlStateView 里从 x=1 开始（左边留给旧竖线），图像中心比容器中心偏右 0.5pt，这里补回。
    doubaoChevronCenterX?.constant = -M.chevronTrailing * h - 0.5
    doubaoChevronCenterY?.constant = M.chevronCenterY * v
  }

  private var lastDoubaoState: State = .collapse

  override public func layoutSubviews() {
    updateDoubaoConstraints()
    // 候选为空时集合视图会直接把状态改回收起，这里让「∨」与细竖线跟上当前状态。
    if usesDoubaoLayout, keyboardContext.candidatesViewState != lastDoubaoState {
      lastDoubaoState = keyboardContext.candidatesViewState
      stateImageView.image = stateImage(lastDoubaoState)
      doubaoSeparator.isHidden = !lastDoubaoState.isCollapse()
    }
    if usesLiquidGlassDividerLayout {
      liquidGlassDivider.isHidden = !shouldShowLiquidGlassDivider
    }
    super.layoutSubviews()
  }

  /// 豆包风格「×」：清空当前输入（与「重输」同一动作）。
  lazy var clearInputButton: UIButton = {
    let button = UIButton(type: .system)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)), for: .normal)
    button.accessibilityLabel = "清空输入"
    button.addTarget(self, action: #selector(clearInputAction), for: .touchUpInside)
    return button
  }()

  @objc func clearInputAction() {
    actionHandler.handle(.release, on: .cleanSpellingArea)
  }

  /// 候选区右边界：豆包风格时接「×」，否则接展开按钮。
  private var candidatesTrailingAnchor: NSLayoutXAxisAnchor {
    // 豆包输入中（c20 截图）右侧只有展开「∨」，没有「×」（× 只在联想状态出现，本键盘无联想）。
    controlStateView.leadingAnchor
  }

  /// 豆包风格「×」的约束（与展开按钮同高、同顶）。
  private func clearInputButtonConstraints(top: NSLayoutYAxisAnchor, height: CGFloat) -> [NSLayoutConstraint] {
    guard isDoubaoCandidateBar, clearInputButton.superview != nil else { return [] }
    return [
      clearInputButton.topAnchor.constraint(equalTo: top),
      clearInputButton.heightAnchor.constraint(equalToConstant: height),
      clearInputButton.widthAnchor.constraint(equalToConstant: 36),
      clearInputButton.trailingAnchor.constraint(equalTo: controlStateView.leadingAnchor),
    ]
  }

  // MARK: - 计算属性

  /// 布局配置
  private var layoutConfig: KeyboardLayoutConfiguration {
    .standard(for: keyboardContext)
  }

  init(style: CandidateBarStyle, actionHandler: KeyboardActionHandler, keyboardContext: KeyboardContext, rimeContext: RimeContext) {
    self.style = style
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    setupContentView()
    combine()
  }

  private func combine() {
    // 3.2.32: 候选栏约束按创建时的 keyboardType 算好后再没变过。先中文九宫格
    // 建栏、再切字母布局时，约束仍是九宫格的（拼音行 15 + 留空 10），而字母
    // 候选 cell 已按满高算，候选词被顶到栏底压到第一排字母键。切换时重算约束。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self = self else { return }
        self.activateViewConstraints()
        self.setNeedsLayout()
        self.layoutIfNeeded()
      }
      .store(in: &subscriptions)
  }

  func setupContentView() {
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  /// 构建视图层次
  override public func constructViewHierarchy() {
    // 非内嵌模式添加拼写区域
    if !keyboardContext.enableEmbeddedInputMode {
      addSubview(phoneticLabel)
    }
    if keyboardContext.swipePaging {
      addSubview(candidatesArea)
      addSubview(controlStateView)
      if isDoubaoCandidateBar {
        verticalLine.isHidden = true
      }
      if usesDoubaoLayout {
        addSubview(doubaoSeparator)
      }
    } else {
      addSubview(candidatesPagingArea)
    }
  }

  /// 激活视图约束
  override public func activateViewConstraints() {
    // 3.2.32: 切布局时重算，先撤掉上一组约束及条件视图，避免残留/重复。
    NSLayoutConstraint.deactivate(activeLayoutConstraints)
    activeLayoutConstraints.removeAll()
    if phoneticBottomGap.superview != nil { phoneticBottomGap.removeFromSuperview() }
    if liquidGlassDivider.superview != nil { liquidGlassDivider.removeFromSuperview() }

    let buttonInsets = layoutConfig.buttonInsets
    let codingAreaHeight: CGFloat = keyboardContext.keyboardType.isAlphabetic ? 0 : keyboardContext.heightOfCodingArea
    let controlStateHeight: CGFloat = keyboardContext.heightOfToolbar - (keyboardContext.enableEmbeddedInputMode ? 0 : codingAreaHeight)
      - (usesLiquidGlassDividerLayout && !usesDoubaoLayout ? Self.liquidGlassDividerGap : 0)
    let candidatesView = keyboardContext.swipePaging ? candidatesArea : candidatesPagingArea
    var constraints: [NSLayoutConstraint] = []

    /// 内嵌模式
    if keyboardContext.enableEmbeddedInputMode {
      if keyboardContext.swipePaging {
        constraints.append(contentsOf: [
          candidatesView.topAnchor.constraint(equalTo: topAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: buttonInsets.left),
          candidatesView.trailingAnchor.constraint(equalTo: candidatesTrailingAnchor, constant: -8),

          controlStateView.heightAnchor.constraint(equalTo: controlStateView.widthAnchor, multiplier: 1.0),
          controlStateView.topAnchor.constraint(equalTo: topAnchor),
          controlStateView.trailingAnchor.constraint(equalTo: trailingAnchor),
          controlStateView.heightAnchor.constraint(equalToConstant: controlStateHeight)
        ] + clearInputButtonConstraints(top: topAnchor, height: controlStateHeight))
      } else {
        constraints.append(contentsOf: [
          candidatesView.topAnchor.constraint(equalTo: topAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: buttonInsets.left),
          candidatesView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -buttonInsets.right)
        ])
      }
    } else if usesDoubaoLayout {
      // r4 真机：拼音行按基线定位；候选 cell 顶 24.7pt、高 32pt；候选区在细竖线左 7.5pt 截止，不压线；「∨」按中心定位。
      let preeditLeading = phoneticLabel.leadingAnchor.constraint(equalTo: leadingAnchor)
      let preeditBaseline = phoneticLabel.firstBaselineAnchor.constraint(equalTo: topAnchor)
      let candidatesTop = candidatesView.topAnchor.constraint(equalTo: topAnchor)
      let candidatesLeading = candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor)
      let separatorCenterX = doubaoSeparator.centerXAnchor.constraint(equalTo: trailingAnchor)
      let separatorCenterY = doubaoSeparator.centerYAnchor.constraint(equalTo: topAnchor)
      let separatorHeight = doubaoSeparator.heightAnchor.constraint(equalToConstant: 18)
      let chevronCenterX = controlStateView.centerXAnchor.constraint(equalTo: trailingAnchor)
      let chevronCenterY = controlStateView.centerYAnchor.constraint(equalTo: topAnchor)
      doubaoPreeditLeading = preeditLeading
      doubaoPreeditBaseline = preeditBaseline
      doubaoCandidatesTop = candidatesTop
      doubaoCandidatesLeading = candidatesLeading
      doubaoSeparatorCenterX = separatorCenterX
      doubaoSeparatorCenterY = separatorCenterY
      doubaoSeparatorHeight = separatorHeight
      doubaoChevronCenterX = chevronCenterX
      doubaoChevronCenterY = chevronCenterY
      constraints.append(contentsOf: [
        preeditLeading,
        preeditBaseline,
        phoneticLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),

        candidatesTop,
        candidatesLeading,
        candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
        candidatesView.trailingAnchor.constraint(equalTo: doubaoSeparator.leadingAnchor, constant: -DoubaoCandidateMetrics.candidatesClipGap * doubaoHorizontalScale),

        separatorCenterX,
        separatorCenterY,
        separatorHeight,
        doubaoSeparator.widthAnchor.constraint(equalToConstant: 1),

        chevronCenterX,
        chevronCenterY,
        controlStateView.widthAnchor.constraint(equalToConstant: 40),
        controlStateView.heightAnchor.constraint(equalToConstant: 40),
      ])
      updateDoubaoConstraints()
    } else {
      if keyboardContext.swipePaging {
        // 液态玻璃竖屏：拼音下方垫 10pt 留空，候选区与展开按钮一起下移，分割线居中于留空。
        if usesLiquidGlassDividerLayout {
          addSubview(phoneticBottomGap)
          addSubview(liquidGlassDivider)
          constraints.append(contentsOf: [
            phoneticBottomGap.leadingAnchor.constraint(equalTo: leadingAnchor),
            phoneticBottomGap.trailingAnchor.constraint(equalTo: trailingAnchor),
            phoneticBottomGap.topAnchor.constraint(equalTo: phoneticLabel.bottomAnchor),
            phoneticBottomGap.heightAnchor.constraint(equalToConstant: Self.liquidGlassDividerGap),

            liquidGlassDivider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: buttonInsets.left),
            liquidGlassDivider.trailingAnchor.constraint(equalTo: candidatesTrailingAnchor, constant: -8),
            liquidGlassDivider.heightAnchor.constraint(equalToConstant: 1),
            liquidGlassDivider.centerYAnchor.constraint(equalTo: phoneticBottomGap.centerYAnchor),
          ])
        }
        let candidatesTopAnchor: NSLayoutYAxisAnchor =
          usesLiquidGlassDividerLayout ? phoneticBottomGap.bottomAnchor : phoneticLabel.bottomAnchor
        constraints.append(contentsOf: [
          phoneticLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.phoneticLeadingMargin),
          phoneticLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
          phoneticLabel.topAnchor.constraint(equalTo: topAnchor),
          phoneticLabel.heightAnchor.constraint(equalToConstant: codingAreaHeight),

          candidatesView.topAnchor.constraint(equalTo: candidatesTopAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: buttonInsets.left),
          candidatesView.trailingAnchor.constraint(equalTo: candidatesTrailingAnchor, constant: -8),

          controlStateView.heightAnchor.constraint(equalTo: controlStateView.widthAnchor, multiplier: 1.0),
          controlStateView.topAnchor.constraint(equalTo: candidatesTopAnchor),
          controlStateView.trailingAnchor.constraint(equalTo: trailingAnchor),
          controlStateView.heightAnchor.constraint(equalToConstant: controlStateHeight)
        ] + clearInputButtonConstraints(top: candidatesTopAnchor, height: controlStateHeight))
      } else {
        constraints.append(contentsOf: [
          phoneticLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.phoneticLeadingMargin),
          phoneticLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
          phoneticLabel.topAnchor.constraint(equalTo: topAnchor),
          phoneticLabel.heightAnchor.constraint(equalToConstant: codingAreaHeight),

          candidatesView.topAnchor.constraint(equalTo: phoneticLabel.bottomAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: buttonInsets.left),
          candidatesView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -buttonInsets.right)
        ])
      }
    }
    activeLayoutConstraints = constraints
    NSLayoutConstraint.activate(constraints)
  }

  override public func setupAppearance() {
    phoneticLabel.font = style.phoneticTextFont
    phoneticLabel.textColor = style.phoneticTextColor
    stateImageView.tintColor = style.candidateTextColor
    if isDoubaoCandidateBar {
      clearInputButton.tintColor = style.candidateTextColor
    }
    if usesDoubaoLayout {
      let dark = keyboardContext.hasDarkColorScheme
      stateImageView.tintColor = DoubaoStyle.candidateChevron(dark: dark)
      doubaoSeparator.backgroundColor = DoubaoStyle.candidateSeparator(dark: dark)
      // 豆包：拼音行不缩字号（「w'z'r'y」16pt），只在极长时才缩。
      phoneticLabel.minimumScaleFactor = 0.7
    }

    if keyboardContext.swipePaging {
      candidatesArea.setupStyle(style)
    } else {
      candidatesPagingArea.setupStyle(style)
    }
  }

  func setStyle(_ style: CandidateBarStyle) {
    self.style = style
    setupAppearance()
  }

  @objc func changeState() {
    let state: State = keyboardContext.candidatesViewState.isCollapse() ? .expand : .collapse
    stateImageView.image = stateImage(state)
    verticalLine.isHidden = state == .expand || isDoubaoCandidateBar
    if usesDoubaoLayout { doubaoSeparator.isHidden = state == .expand }

    keyboardContext.candidatesViewState = state
    // 先赋值再判定，判定读的是新状态。
    if usesLiquidGlassDividerLayout {
      liquidGlassDivider.isHidden = !shouldShowLiquidGlassDivider
    }
  }

  // 状态图片
  func stateImage(_ state: State) -> UIImage? {
    if usesDoubaoLayout {
      // r4 真机「∨」：墨迹 15.4×8.4pt、线宽 1.6pt（代码自绘）；展开后为「∧」。
      typealias M = DoubaoCandidateMetrics
      let s = keyboardContext.doubaoPortraitWidth / 440
      return DoubaoGlyphs.chevronDownImage(width: M.chevronWidth * s, height: M.chevronHeight * s, lineWidth: M.chevronLineWidth, topPadding: 0, pointingUp: state != .collapse)
    }
    let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular, scale: .default)
    return state == .collapse
      ? UIImage(systemName: "chevron.down", withConfiguration: config)
      : UIImage(systemName: "chevron.up", withConfiguration: config)
  }
}
