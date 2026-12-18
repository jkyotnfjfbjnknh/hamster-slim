//
//  KeyboardToolbarView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import HamsterUIKit
import UIKit

/**
 键盘工具栏

 用于显示：
 1. 候选文字，包含横向部分文字显示及下拉显示全部文字
 2. 常用功能视图
 */
class KeyboardToolbarView: NibLessView {
  private let appearance: KeyboardAppearance
  private let actionHandler: KeyboardActionHandler
  private let keyboardContext: KeyboardContext
  private var rimeContext: RimeContext
  private var style: CandidateBarStyle
  private var userInterfaceStyle: UIUserInterfaceStyle
  private var oldBounds: CGRect = .zero
  private var subscriptions = Set<AnyCancellable>()

  /// 常用功能项: 仓输入法App
  lazy var iconButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(UIImage(systemName: "r.circle"), for: .normal)
    button.setPreferredSymbolConfiguration(.init(font: .systemFont(ofSize: 18), scale: .default), forImageIn: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(openHamsterAppTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(openHamsterAppTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)

    return button
  }()

  /// 解散键盘 Button
  lazy var dismissKeyboardButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(UIImage(systemName: "chevron.down.circle"), for: .normal)
    button.setPreferredSymbolConfiguration(.init(font: .systemFont(ofSize: 18), scale: .default), forImageIn: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(dismissKeyboardTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(dismissKeyboardTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  // MARK: - 豆包风格工具栏（未输入时）

  /// 豆包风格是否生效（iPhone 非浮动）。
  private var isDoubaoToolbar: Bool {
    keyboardContext.isDoubaoStyleEnabled && keyboardContext.deviceType == .phone && !keyboardContext.isKeyboardFloating
  }

  /// 豆包风格几何按竖屏屏宽等比换算（见 DoubaoMetrics）。
  private var doubaoWidth: CGFloat { keyboardContext.doubaoPortraitWidth }
  private var doubaoButtonDiameter: CGFloat { DoubaoMetrics.toolbarButtonDiameter(width: doubaoWidth) }

  /// 左侧圆形「田字四叶」按钮（App Store 截图 as1 的四瓣图标，代码自绘）：打开仓输入法 App（与原工具栏的应用图标按钮同一动作）。
  lazy var doubaoMenuButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(DoubaoGlyphs.fourPetalImage(side: (doubaoButtonDiameter * 0.49).rounded(), lineWidth: 2), for: .normal)
    button.layer.cornerRadius = doubaoButtonDiameter / 2
    button.accessibilityLabel = "工具箱"
    button.addTarget(self, action: #selector(doubaoButtonTouchDown(_:)), for: .touchDown)
    button.addTarget(self, action: #selector(doubaoMenuTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(doubaoButtonTouchEnd(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    return button
  }()

  /// 「🎙 点击说话」胶囊：本版离线不支持语音，点按只在候选栏位置短暂提示。
  lazy var doubaoVoiceButton: UIControl = {
    let control = UIControl(frame: .zero)
    control.translatesAutoresizingMaskIntoConstraints = false
    control.layer.cornerRadius = doubaoButtonDiameter / 2
    control.accessibilityLabel = "点击说话"

    let stack = UIStackView(arrangedSubviews: [doubaoMicImageView, doubaoVoiceLabel])
    stack.axis = .horizontal
    stack.alignment = .center
    // r3 真机：麦克风与文字间可见空隙约 4.7pt。
    stack.spacing = 3.8
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    control.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: control.centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: control.centerYAnchor),
    ])

    control.addTarget(self, action: #selector(doubaoButtonTouchDown(_:)), for: .touchDown)
    control.addTarget(self, action: #selector(doubaoVoiceTouchUpAction), for: .touchUpInside)
    control.addTarget(self, action: #selector(doubaoButtonTouchEnd(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    return control
  }()

  lazy var doubaoMicImageView: UIImageView = {
    // 代码自绘麦克风，r3 真机约 14.9×18.6pt。
    let view = UIImageView(image: DoubaoGlyphs.micImage())
    view.contentMode = .center
    return view
  }()

  lazy var doubaoVoiceLabel: UILabel = {
    let label = UILabel(frame: .zero)
    // r3 真机：单字约 13.3pt 宽、字距 15.5pt/字 → 15pt 常规 + 0.5 字距（3.2.1 的 17pt 大 13%）。
    label.attributedText = NSAttributedString(string: "点击说话", attributes: [.kern: 0.5, .font: UIFont.systemFont(ofSize: 15, weight: .regular)])
    label.font = UIFont.systemFont(ofSize: 15, weight: .regular)
    return label
  }()

  /// 最右圆形「∨」按钮：收起键盘（r3 真机：直径 34pt、右边距 12pt，∨ 约 13.5×7.5pt、比圆心低约 0.7pt）。
  lazy var doubaoDismissButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(DoubaoGlyphs.chevronDownImage(), for: .normal)
    button.layer.cornerRadius = doubaoButtonDiameter / 2
    button.accessibilityLabel = "收起键盘"
    button.addTarget(self, action: #selector(doubaoButtonTouchDown(_:)), for: .touchDown)
    button.addTarget(self, action: #selector(dismissKeyboardTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(doubaoButtonTouchEnd(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    return button
  }()

  /// 候选栏位置的短暂提示（如「离线版不支持语音」）。
  lazy var doubaoToastLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.textAlignment = .center
    label.font = UIFont.systemFont(ofSize: 15, weight: .regular)
    label.alpha = 0
    label.isUserInteractionEnabled = false
    return label
  }()

  /// 123 数字层与符号页顶部的快捷符号条（IMG_1424 / IMG_1427：，？@ . / ： ～ - 。！ … | ×）。
  lazy var doubaoQuickSymbolBar: DoubaoQuickSymbolBar = {
    let view = DoubaoQuickSymbolBar(keyboardContext: keyboardContext, actionHandler: actionHandler)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.isHidden = true
    return view
  }()

  private func isDoubaoSymbolLayer(_ type: KeyboardType) -> Bool {
    switch type {
    case .numericNineGrid, .classifySymbolic, .classifySymbolicOfLight: return true
    default: return false
    }
  }

  /// 3.2.20 修复：九键下文预测展示中（已上屏、userInputKey 为空，但
  /// predictionCandidates 非空）时，候选栏须顶替常用功能栏。3.2.19 的
  /// 可见性逻辑只看 userInputKey，上屏后候选栏立刻被藏回，预测词写进
  /// suggestions 也显示不出来（皇上真机实证「根本没有预测」）。
  private var predictionBarActive: Bool { !rimeContext.predictionCandidates.isEmpty }

  /// 3.2.30: 字母布局英文联想在场时也要顶替常用功能栏。字母直接上屏
  /// 不走 RIME，userInputKey 恒为空；只按 userInputKey/预测裁决可见性时
  /// 候选栏永远是隐藏的，联想候选算出来也看不到。
  private var englishSuggestionBarActive: Bool {
    keyboardContext.keyboardType.isAlphabetic
      && !keyboardContext.englishSuggestionStore.candidates.isEmpty
  }

  /// 3.2.37: 粘贴板提示项在场时也要顶替常用功能栏（仅非豆包分支）。
  private var pasteboardHintBarActive: Bool {
    !keyboardContext.isDoubaoStyleEnabled
      && keyboardContext.pasteboardHintStore.hintCandidate != nil
  }

  private func updateDoubaoQuickSymbolBar() {
    guard doubaoQuickSymbolBar.superview != nil else { return }
    let show = isDoubaoSymbolLayer(keyboardContext.keyboardType) && rimeContext.userInputKey.isEmpty
    doubaoQuickSymbolBar.isHidden = !show
    if rimeContext.userInputKey.isEmpty { commonFunctionBar.isHidden = show || predictionBarActive }
  }

  /// 提示序号：连点时只让最后一次的隐藏生效。
  private var doubaoToastSerial = 0

  // TODO: 常用功能栏
  lazy var commonFunctionBar: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 候选文字视图
  lazy var candidateBarView: CandidateBarView = {
    let view = CandidateBarView(
      style: style,
      actionHandler: actionHandler,
      keyboardContext: keyboardContext,
      rimeContext: rimeContext
    )
    return view
  }()

  init(appearance: KeyboardAppearance, actionHandler: KeyboardActionHandler, keyboardContext: KeyboardContext, rimeContext: RimeContext) {
    self.appearance = appearance
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    // KeyboardToolbarView 为 candidateBarStyle 样式根节点, 这里生成一次，减少计算次数
    self.style = appearance.candidateBarStyle
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    setupSubview()

    combine()
  }

  func setupSubview() {
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      setupAppearance()
      candidateBarView.setStyle(self.style)
    }
  }

  override func constructViewHierarchy() {
    addSubview(commonFunctionBar)
    if isDoubaoToolbar {
      // r3 真机（iOS 26）：左侧田字钮 +「点击说话」胶囊，右侧圆形「∨」收起键盘；工具栏上向下轻扫也能收起。
      commonFunctionBar.addSubview(doubaoMenuButton)
      commonFunctionBar.addSubview(doubaoVoiceButton)
      commonFunctionBar.addSubview(doubaoDismissButton)
      addSubview(doubaoToastLabel)
      addSubview(doubaoQuickSymbolBar)
      let swipe = UISwipeGestureRecognizer(target: self, action: #selector(dismissKeyboardTouchUpAction))
      swipe.direction = .down
      commonFunctionBar.addGestureRecognizer(swipe)
      return
    }
    if keyboardContext.displayAppIconButton {
      commonFunctionBar.addSubview(iconButton)
    }
    if keyboardContext.displayKeyboardDismissButton {
      commonFunctionBar.addSubview(dismissKeyboardButton)
    }
  }

  override func activateViewConstraints() {
    var constraints: [NSLayoutConstraint] = [
      commonFunctionBar.topAnchor.constraint(equalTo: topAnchor),
      commonFunctionBar.bottomAnchor.constraint(equalTo: bottomAnchor),
      commonFunctionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
      commonFunctionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
    ]

    if isDoubaoToolbar {
      // r3 真机：圆钮 / 胶囊 / ∨ 直径 34pt、左右边距 12pt、圆钮与胶囊间距 12pt、胶囊宽 112pt（均按屏宽等比）；
      // 按钮中心距键盘顶 34.25pt（工具栏中线下移 4pt，竖屏）。
      let d = doubaoButtonDiameter
      let centerOffset: CGFloat = keyboardContext.interfaceOrientation.isLandscape ? 0 : DoubaoMetrics.toolbarButtonDownShift
      constraints.append(contentsOf: [
        doubaoMenuButton.leadingAnchor.constraint(equalTo: commonFunctionBar.leadingAnchor, constant: DoubaoMetrics.toolbarSideMargin(width: doubaoWidth)),
        doubaoMenuButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor, constant: centerOffset),
        doubaoMenuButton.widthAnchor.constraint(equalToConstant: d),
        doubaoMenuButton.heightAnchor.constraint(equalToConstant: d),

        doubaoVoiceButton.leadingAnchor.constraint(equalTo: doubaoMenuButton.trailingAnchor, constant: DoubaoMetrics.toolbarSpacing(width: doubaoWidth)),
        doubaoVoiceButton.centerYAnchor.constraint(equalTo: doubaoMenuButton.centerYAnchor),
        doubaoVoiceButton.widthAnchor.constraint(equalToConstant: DoubaoMetrics.toolbarPillWidth(width: doubaoWidth)),
        doubaoVoiceButton.heightAnchor.constraint(equalToConstant: d),

        doubaoDismissButton.trailingAnchor.constraint(equalTo: commonFunctionBar.trailingAnchor, constant: -DoubaoMetrics.toolbarSideMargin(width: doubaoWidth)),
        doubaoDismissButton.centerYAnchor.constraint(equalTo: doubaoMenuButton.centerYAnchor),
        doubaoDismissButton.widthAnchor.constraint(equalToConstant: d),
        doubaoDismissButton.heightAnchor.constraint(equalToConstant: d),

        doubaoToastLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: centerOffset),
        doubaoToastLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
        doubaoToastLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
        doubaoQuickSymbolBar.topAnchor.constraint(equalTo: topAnchor),
        doubaoQuickSymbolBar.leadingAnchor.constraint(equalTo: leadingAnchor),
        doubaoQuickSymbolBar.trailingAnchor.constraint(equalTo: trailingAnchor),
        doubaoQuickSymbolBar.heightAnchor.constraint(equalToConstant: keyboardContext.heightOfToolbar),
      ])
      NSLayoutConstraint.activate(constraints)
      return
    }

    if keyboardContext.displayAppIconButton {
      constraints.append(contentsOf: [
        iconButton.leadingAnchor.constraint(equalTo: commonFunctionBar.leadingAnchor),
        iconButton.heightAnchor.constraint(equalTo: iconButton.widthAnchor),
        iconButton.topAnchor.constraint(lessThanOrEqualTo: commonFunctionBar.topAnchor),
        commonFunctionBar.bottomAnchor.constraint(greaterThanOrEqualTo: iconButton.bottomAnchor),
        iconButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      ])
    }

    if keyboardContext.displayKeyboardDismissButton {
      constraints.append(contentsOf: [
        dismissKeyboardButton.heightAnchor.constraint(equalTo: dismissKeyboardButton.widthAnchor),
        dismissKeyboardButton.trailingAnchor.constraint(equalTo: commonFunctionBar.trailingAnchor),
        dismissKeyboardButton.topAnchor.constraint(lessThanOrEqualTo: commonFunctionBar.topAnchor),
        commonFunctionBar.bottomAnchor.constraint(greaterThanOrEqualTo: dismissKeyboardButton.bottomAnchor),
        dismissKeyboardButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      ])
    }

    NSLayoutConstraint.activate(constraints)
  }

  override func setupAppearance() {
    self.style = appearance.candidateBarStyle
    if isDoubaoToolbar {
      let dark = keyboardContext.hasDarkColorScheme
      let background = DoubaoStyle.toolbarButtonBackground(dark: dark)
      let foreground = DoubaoStyle.toolbarForeground(dark: dark)
      for view in [doubaoMenuButton, doubaoVoiceButton, doubaoDismissButton] as [UIView] {
        view.backgroundColor = background
        view.tintColor = foreground
      }
      doubaoMicImageView.tintColor = foreground
      doubaoVoiceLabel.textColor = foreground
      doubaoToastLabel.textColor = foreground
      doubaoQuickSymbolBar.applyColors()
      return
    }
    if keyboardContext.displayAppIconButton {
      iconButton.tintColor = style.toolbarButtonFrontColor
    }
    if keyboardContext.displayKeyboardDismissButton {
      dismissKeyboardButton.tintColor = style.toolbarButtonFrontColor
    }
  }

  func combine() {
    if isDoubaoToolbar {
      keyboardContext.keyboardTypePublished
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.updateDoubaoQuickSymbolBar() }
        .store(in: &subscriptions)
      DispatchQueue.main.async { [weak self] in self?.updateDoubaoQuickSymbolBar() }
    }
    rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in
        guard let self = self else { return }

        // 检测是否启用内嵌编码
        guard !keyboardContext.enableEmbeddedInputMode else { return }
        if self.keyboardContext.keyboardType.isChineseNineGrid {
          // Debug
          // self.phoneticArea.text = inputKeys + " | " + self.rimeContext.t9UserInputKey
          candidateBarView.phoneticLabel.text = self.rimeContext.t9UserInputKey
        } else if self.isDoubaoToolbar {
          // 豆包（r4 真机）：拼音预编辑用单引号分隔音节「w'z'r'y」，RIME 的空格分隔换成 '。
          candidateBarView.phoneticLabel.text = $0.replacingOccurrences(of: " ", with: "'")
        } else {
          candidateBarView.phoneticLabel.text = $0
        }

        let userInputKey = rimeContext.userInputKey
        if !userInputKey.isEmpty, self.doubaoToastLabel.superview != nil {
          self.doubaoToastSerial += 1
          self.doubaoToastLabel.alpha = 0
          self.commonFunctionBar.alpha = 1
        }
        self.refreshCandidateBarVisibility()
      }
      .store(in: &subscriptions)
    // 3.2.23: 预测变化也要翻面候选栏——播种（弹出/光标移动）不改
    // userInputKey，只订 userInputKey 时预测算出来了也显示不出来。
    rimeContext.predictionCandidatesPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self = self else { return }
        guard !keyboardContext.enableEmbeddedInputMode else { return }
        self.refreshCandidateBarVisibility()
      }
      .store(in: &subscriptions)
    // 3.2.30: 英文联想候选变化时翻面候选栏（字母布局下无拼音行文字）。
    keyboardContext.englishSuggestionStore.$candidates
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self = self else { return }
        guard !keyboardContext.enableEmbeddedInputMode else { return }
        if keyboardContext.keyboardType.isAlphabetic {
          candidateBarView.phoneticLabel.text = ""
        }
        self.refreshCandidateBarVisibility()
      }
      .store(in: &subscriptions)
    // 3.2.37: 粘贴板提示出现/消失时翻面候选栏。
    keyboardContext.pasteboardHintStore.$hintCandidate
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self = self else { return }
        guard !keyboardContext.enableEmbeddedInputMode else { return }
        self.refreshCandidateBarVisibility()
      }
      .store(in: &subscriptions)
    // 3.2.43: AI 结果态优先级最高：候选栏/预测/粘贴板提示一律让位。
    keyboardContext.aiPolishStore.$phase
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self = self else { return }
        guard !keyboardContext.enableEmbeddedInputMode else { return }
        self.refreshCandidateBarVisibility()
      }
      .store(in: &subscriptions)
    // 3.2.30: 切到字母布局时清掉残留拼音行文字并重裁决候选栏显隐。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] type in
        guard let self = self else { return }
        guard !keyboardContext.enableEmbeddedInputMode else { return }
        if type.isAlphabetic {
          candidateBarView.phoneticLabel.text = ""
        }
        self.refreshCandidateBarVisibility()
      }
      .store(in: &subscriptions)
  }

  /// 候选栏/功能栏显隐的唯一裁决处：组字中、预测在场或字母布局
  /// 英文联想在场时候选栏显示。
  private func refreshCandidateBarVisibility() {
    let userInputKey = rimeContext.userInputKey
    // 3.2.43: AI 结果态优先级最高，候选栏/预测/粘贴板提示全部让位。
    let aiResultActive = keyboardContext.aiPolishStore.isShowingResult
    let showCandidateBar = !aiResultActive && (!userInputKey.isEmpty || predictionBarActive || englishSuggestionBarActive || pasteboardHintBarActive)
    commonFunctionBar.isHidden = aiResultActive || showCandidateBar
    candidateBarView.isHidden = aiResultActive || !showCandidateBar
    updateDoubaoQuickSymbolBar()
    if !candidateBarView.isHidden, candidateBarView.superview == nil {
      candidateBarView.setStyle(style)
      addSubview(candidateBarView)
      candidateBarView.fillSuperview()
    }
    candidateBarView.refreshLiquidGlassDivider()
  }

  /// 点田字钮打开工具箱（由 KeyboardRootView 接管）；没有接管时退回原来的「打开主 App」。
  var onToolboxTap: (() -> Void)?

  @objc func doubaoMenuTouchUpAction() {
    actionHandler.handle(.press, on: .character(""))
    if let onToolboxTap { onToolboxTap() } else { openHamsterAppTouchUpAction() }
  }

  @objc func doubaoButtonTouchDown(_ sender: UIView) {
    sender.backgroundColor = DoubaoStyle.toolbarButtonPressedBackground(dark: keyboardContext.hasDarkColorScheme)
  }

  @objc func doubaoButtonTouchEnd(_ sender: UIView) {
    sender.backgroundColor = DoubaoStyle.toolbarButtonBackground(dark: keyboardContext.hasDarkColorScheme)
  }

  /// 点击说话：离线版不支持语音，只在候选栏位置短暂提示，不报错、不联网。
  @objc func doubaoVoiceTouchUpAction() {
    actionHandler.handle(.press, on: .character(""))
    showDoubaoToast("离线版不支持语音")
  }

  func showDoubaoToast(_ text: String) {
    doubaoToastSerial += 1
    let serial = doubaoToastSerial
    doubaoToastLabel.text = text
    UIView.animate(withDuration: 0.15) {
      self.commonFunctionBar.alpha = 0
      self.doubaoToastLabel.alpha = 1
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
      guard let self = self, self.doubaoToastSerial == serial else { return }
      UIView.animate(withDuration: 0.25) {
        self.commonFunctionBar.alpha = 1
        self.doubaoToastLabel.alpha = 0
      }
    }
  }

  @objc func dismissKeyboardTouchDownAction() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func dismissKeyboardTouchUpAction() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    actionHandler.handle(.release, on: .dismissKeyboard)
  }

  @objc func openHamsterAppTouchDownAction() {
    iconButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func openHamsterAppTouchUpAction() {
    iconButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
    actionHandler.handle(.release, on: .url(URL(string: "hamster://dev.fuxiao.app.hamster/main"), id: "openHamster"))
  }

  @objc func touchCancel() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    iconButton.backgroundColor = style.toolbarButtonBackgroundColor
  }
}
