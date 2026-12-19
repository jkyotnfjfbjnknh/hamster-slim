//
//  KeyboardRootView.swift
//
//
//  Created by morse on 2023/8/14.
//

import Combine
import HamsterKit
import HamsterUIKit
import OSLog
import UIKit

/**
 键盘根视图
 */
class KeyboardRootView: NibLessView {
  public typealias KeyboardWidth = CGFloat
  public typealias KeyboardItemWidth = CGFloat

  // MARK: - Properties

  private let keyboardLayoutProvider: KeyboardLayoutProvider
  private let actionHandler: KeyboardActionHandler
  private let appearance: KeyboardAppearance
  private let layoutConfig: KeyboardLayoutConfiguration
  private var actionCalloutContext: ActionCalloutContext
  private var calloutContext: KeyboardCalloutContext
  private var inputCalloutContext: InputCalloutContext
  private var keyboardContext: KeyboardContext
  private var rimeContext: RimeContext

  private var subscriptions = Set<AnyCancellable>()

  /// 当前键盘类型
  private var currentKeyboardType: KeyboardType

  /// 当前屏幕方向
  private var interfaceOrientation: InterfaceOrientation

  /// 当前界面样式
  private var userInterfaceStyle: UIUserInterfaceStyle

  /// 键盘是否浮动
  private var isKeyboardFloating: Bool

  /// 工具栏收起时约束
  private var toolbarCollapseDynamicConstraints = [NSLayoutConstraint]()

  /// 工具栏展开时约束
  private var toolbarExpandDynamicConstraints = [NSLayoutConstraint]()

  /// 工具栏高度约束
  private var toolbarHeightConstraint: NSLayoutConstraint?

  /// 候选文字视图状态
  private var candidateViewState: CandidateBarView.State

  /// 非主键盘的临时键盘Cache
  // private var tempKeyboardViewCache: [KeyboardType: UIView] = [:]

  // MARK: - 计算属性

//  private var actionCalloutStyle: KeyboardActionCalloutStyle {
//    var style = appearance.actionCalloutStyle
//    let insets = layoutConfig.buttonInsets
//    style.callout.buttonInset = insets
//    return style
//  }

//  private var inputCalloutStyle: KeyboardInputCalloutStyle {
//    var style = appearance.inputCalloutStyle
//    let insets = layoutConfig.buttonInsets
//    style.callout.buttonInset = insets
//    return style
//  }

  // MARK: - subview

  /// 26键键盘，包含默认中文26键及英文26键
  /// 注意：计算属性， 在 primaryKeyboardView 闭包中按需创建
  private var standerSystemKeyboard: StanderSystemKeyboard {
    let view = StanderSystemKeyboard(
      keyboardLayoutProvider: keyboardLayoutProvider,
      appearance: appearance,
      actionHandler: actionHandler,
      keyboardContext: keyboardContext,
      rimeContext: rimeContext,
      calloutContext: calloutContext
    )
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }

  /// 中文九宫格键盘
  /// 注意：计算属性， 在 primaryKeyboardView 闭包中按需创建
  private var chineseNineGridKeyboardView: ChineseNineGridKeyboard {
    let view = ChineseNineGridKeyboard(
      keyboardLayoutProvider: keyboardLayoutProvider,
      actionHandler: actionHandler,
      appearance: appearance,
      keyboardContext: keyboardContext,
      calloutContext: calloutContext,
      rimeContext: rimeContext
    )
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }

  /// 数字九宫格键盘
  /// 注意：计算属性
  private var numericNineGridKeyboardView: UIView {
    let view = NumericNineGridKeyboard(
      actionHandler: actionHandler,
      appearance: appearance,
      keyboardContext: keyboardContext,
      calloutContext: calloutContext,
      rimeContext: rimeContext
    )
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }

  /// 符号分类键盘
  /// 注意：计算属性
  private var classifySymbolicKeyboardView: ClassifySymbolicKeyboard {
    let view = ClassifySymbolicKeyboard(
      actionHandler: actionHandler,
      appearance: appearance,
      layoutProvider: keyboardLayoutProvider,
      keyboardContext: keyboardContext
    )
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }

  /// emoji键盘
  /// 注意：计算属性
  private var emojisKeyboardView: UIView {
    // TODO:
    let view = UIView()
    view.backgroundColor = .red
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }

  /// 工具栏
  private lazy var toolbarView: UIView = {
    let view = KeyboardToolbarView(appearance: appearance, actionHandler: actionHandler, keyboardContext: keyboardContext, rimeContext: rimeContext)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 3.2.43: AI 结果态回调（由 KeyboardInputViewController 注入）。
  var onAIPolishReplace: (() -> Void)?
  var onAIPolishRetry: (() -> Void)?
  var onAIPolishCancel: (() -> Void)?

  /// 3.2.43: AI 润色结果面板（占满整个键盘区域，所有按键与候选栏消失）。
  private lazy var aiPolishResultView: AIPolishResultView = {
    let view = AIPolishResultView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.isHidden = true
    view.onReplace = { [weak self] in self?.onAIPolishReplace?() }
    view.onRetry = { [weak self] in self?.onAIPolishRetry?() }
    view.onCancel = { [weak self] in self?.onAIPolishCancel?() }
    return view
  }()

  /// 3.2.43: 键盘上方短提示条（正在润色 / 失败原因 / 放弃替换）。
  private lazy var aiPolishToastView: AIPolishToastView = {
    let view = AIPolishToastView(frame: .zero)
    view.isHidden = true
    view.alpha = 0
    return view
  }()

  /// 主键盘
  private lazy var primaryKeyboardView: UIView = {
    if let view = chooseKeyboard(keyboardType: keyboardContext.keyboardType) {
      return view
    }
    return standerSystemKeyboard
  }()

  // MARK: - Initializations

  /**
   Create a system keyboard with custom button views.

   The provided `buttonView` builder will be used to build
   the full button view for every layout item.

   - Parameters:
     - keyboardLayoutProvider: The keyboard layout provider to use.
     - appearance: The keyboard appearance to use.
     - actionHandler: The action handler to use.
     - autocompleteContext: The autocomplete context to use.
     - autocompleteToolbar: The autocomplete toolbar mode to use.
     - autocompleteToolbarAction: The action to trigger when tapping an autocomplete suggestion.
     - keyboardContext: The keyboard context to use.
     - calloutContext: The callout context to use.
     - width: The keyboard width.
   */
  public init(
    keyboardLayoutProvider: KeyboardLayoutProvider,
    appearance: KeyboardAppearance,
    actionHandler: KeyboardActionHandler,
    keyboardContext: KeyboardContext,
    calloutContext: KeyboardCalloutContext?,
    rimeContext: RimeContext
  ) {
    self.keyboardLayoutProvider = keyboardLayoutProvider
    self.layoutConfig = .standard(for: keyboardContext)
    self.actionHandler = actionHandler
    self.appearance = appearance
    self.keyboardContext = keyboardContext
    self.calloutContext = calloutContext ?? .disabled
    self.actionCalloutContext = calloutContext?.action ?? .disabled
    self.inputCalloutContext = calloutContext?.input ?? .disabled
    self.rimeContext = rimeContext
    self.candidateViewState = keyboardContext.candidatesViewState
    self.currentKeyboardType = keyboardContext.keyboardType
    self.interfaceOrientation = keyboardContext.interfaceOrientation
    self.isKeyboardFloating = keyboardContext.isKeyboardFloating
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    // Test
//    let view = UIView()
//    view.frame = CGRect(origin: .zero, size: CGSize(width: 100, height: 100))
//    view.backgroundColor = .yellow
//    addSubview(view)

    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()

    combine()

    if let toolbar = toolbarView as? KeyboardToolbarView {
      toolbar.onToolboxTap = { [weak self] in self?.showToolbox() }
    }
    // 「键盘调节」拖完滑杆会重建整个键盘视图：重建后回到工具箱那一页。
    if DoubaoToolboxView.reopenPanel != nil, keyboardContext.isDoubaoStyleEnabled {
      showToolbox()
    }
  }

  // MARK: - 豆包风格工具箱

  private var toolboxView: DoubaoToolboxView?

  /// 打开工具箱：盖住工具栏和键盘区（下面两层先隐藏，键盘高度不变）。
  func showToolbox(page: Int = 0) {
    guard toolboxView == nil else { return }
    let view = DoubaoToolboxView(keyboardContext: keyboardContext, actionHandler: actionHandler) { [weak self] in
      self?.hideToolbox()
    }
    view.frame = bounds
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(view)
    toolboxView = view
    toolbarView.isHidden = true
    primaryKeyboardView.isHidden = true
    if page > 0 {
      view.layoutIfNeeded()
      view.scrollToPage(page)
    }
  }

  func hideToolbox() {
    toolboxView?.removeFromSuperview()
    toolboxView = nil
    toolbarView.isHidden = false
    primaryKeyboardView.isHidden = false
  }

  deinit {
    subviews.forEach { $0.removeFromSuperview() }
  }

  // MARK: - 豆包风格移动光标模式

  private var cursorModeLabel: UILabel?

  /// 长按空格到时（IMG_1436）：按键只留底色（文字、图标、左侧符号列内容都隐藏），
  /// 工具栏内容隐藏，换成居中的灰字「上下左右移动光标」；松手恢复。
  func setDoubaoCursorMode(_ active: Bool) {
    guard keyboardContext.isDoubaoStyleEnabled, toolboxView == nil else { return }
    guard active != (cursorModeLabel != nil) else { return }
    func walk(_ view: UIView) {
      if let button = view as? KeyboardButton {
        button.buttonContentView.subviews.forEach { $0.alpha = active ? 0 : 1 }
        return
      }
      if let list = view as? UICollectionView {
        list.visibleCells.forEach { $0.contentView.alpha = active ? 0 : 1 }
        list.isUserInteractionEnabled = !active
        // 列表分隔线画在 cell 上：整体淡掉内容层即可。
        list.subviews.filter { !($0 is UICollectionViewCell) }.forEach { $0.alpha = active ? 0 : 1 }
        list.visibleCells.forEach { $0.backgroundView?.alpha = 1 }
        list.visibleCells.forEach { cell in cell.subviews.filter { $0 !== cell.contentView && $0 !== cell.backgroundView }.forEach { $0.alpha = active ? 0 : 1 } }
        return
      }
      view.subviews.forEach(walk)
    }
    walk(primaryKeyboardView)
    toolbarView.subviews.forEach { $0.alpha = active ? 0 : 1 }
    if active {
      let label = UILabel()
      label.text = "上下左右移动光标"
      label.textAlignment = .center
      label.font = .systemFont(ofSize: 16)
      label.textColor = DoubaoStyle.toolbarForeground(dark: keyboardContext.hasDarkColorScheme)
      // 真机 IMG_1436：文字中心比工具栏中心低约 2.5pt。
      label.frame = toolbarView.frame.offsetBy(dx: 0, dy: 2.5)
      label.autoresizingMask = [.flexibleWidth]
      label.isUserInteractionEnabled = false
      addSubview(label)
      cursorModeLabel = label
    } else {
      cursorModeLabel?.removeFromSuperview()
      cursorModeLabel = nil
    }
  }

  override func setupAppearance() {
    // 液态玻璃（iOS 26 样式）开关不改背景：背景和 b24 一样近乎透明，系统自己的键盘底色透上来。
    // （b27 把各层背景设成 .clear 后，按键被系统整体压暗、还多出两条横向细线，已回退。）
    backgroundColor = appearance.backgroundStyle.backgroundColor
    contentMode = .redraw
  }

  /// 液态玻璃（iOS 26 样式）：系统键盘两侧比我们多留约 3.5pt。
  /// 豆包风格：竖屏两侧不另留边（iOS 真机 ref3：最外侧按键距屏边正好是半个键间空隙，即按键自身内边距）；
  /// 横屏无参考图，沿用约 3pt（估值）。
  private var glassSideInset: CGFloat {
    if keyboardContext.isDoubaoStyleEnabled, keyboardContext.deviceType == .phone, !keyboardContext.isKeyboardFloating {
      return keyboardContext.interfaceOrientation.isPortrait ? 0 : 3
    }
    return keyboardContext.isLiquidGlassEnabled ? 3.5 : 0
  }

  // MARK: - Layout

  /// 构建视图层次
  override func constructViewHierarchy() {
    if keyboardContext.enableToolbar {
      addSubview(toolbarView)
      addSubview(primaryKeyboardView)
    } else {
      addSubview(primaryKeyboardView)
    }
    addSubview(aiPolishToastView)
  }

  /// 激活约束
  override func activateViewConstraints() {
    if keyboardContext.enableToolbar {
      // 工具栏高度约束，可随配置调整高度
      toolbarHeightConstraint = toolbarView.heightAnchor.constraint(equalToConstant: keyboardContext.heightOfToolbar)

      // 工具栏静态约束
      let toolbarStaticConstraint = createToolbarStaticConstraints()

      // 工具栏收缩时动态约束
      toolbarCollapseDynamicConstraints = createToolbarCollapseDynamicConstraints()

      // 工具栏展开时动态约束
      toolbarExpandDynamicConstraints = createToolbarExpandDynamicConstraints()

      NSLayoutConstraint.activate(toolbarStaticConstraint + toolbarCollapseDynamicConstraints + [toolbarHeightConstraint!])
    } else {
      NSLayoutConstraint.activate(createNoToolbarConstraints())
    }
    NSLayoutConstraint.activate([
      aiPolishToastView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      aiPolishToastView.centerXAnchor.constraint(equalTo: centerXAnchor),
      aiPolishToastView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
      aiPolishToastView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
    ])
  }

  // MARK: - AI 润色结果态（3.2.43）

  /// 3.2.46: 把 AI 结果面板铺满整个键盘区域（盖住工具栏/候选栏与全部按键）。
  private func showAIPolishPanelIfNeeded() {
    if aiPolishResultView.superview == nil {
      addSubview(aiPolishResultView)
      NSLayoutConstraint.activate([
        aiPolishResultView.topAnchor.constraint(equalTo: topAnchor),
        aiPolishResultView.bottomAnchor.constraint(equalTo: bottomAnchor),
        aiPolishResultView.leadingAnchor.constraint(equalTo: leadingAnchor),
        aiPolishResultView.trailingAnchor.constraint(equalTo: trailingAnchor),
      ])
    }
    aiPolishResultView.isHidden = false
    toolbarView.isHidden = true
    primaryKeyboardView.isHidden = true
    bringSubviewToFront(aiPolishResultView)
    if !aiPolishToastView.isHidden { bringSubviewToFront(aiPolishToastView) }
  }

  private func updateAIPolishOverlay(_ phase: AIPolishPhase) {
    switch phase {
    case .requesting:
      // 3.2.46: 点 AI 后隐藏所有按键，结果面板区域中心显示「正在润色…」。
      showAIPolishPanelIfNeeded()
      aiPolishResultView.showPolishing()
      aiPolishToastView.hide()
    case .result(_, let polished, _):
      showAIPolishPanelIfNeeded()
      aiPolishResultView.update(result: polished)
      if !aiPolishToastView.isHidden { bringSubviewToFront(aiPolishToastView) }
    case .failed(let reason):
      // 3.2.46: 失败态保留面板显示具体原因，只给「取消」返回输入法。
      showAIPolishPanelIfNeeded()
      aiPolishResultView.showFailure(reason: reason)
      aiPolishToastView.hide()
    default:
      if keyboardContext.aiPolishStore.isPreparingRequest {
        // 3.2.46: 点 AI 后等扩展取文/宿主刷新前文期间，也先盖住按键区显示润色中。
        showAIPolishPanelIfNeeded()
        aiPolishResultView.showPolishing()
        aiPolishToastView.hide()
        return
      }
      guard aiPolishResultView.superview != nil else { return }
      aiPolishResultView.isHidden = true
      let toolboxOpen = toolboxView != nil
      toolbarView.isHidden = toolboxOpen
      primaryKeyboardView.isHidden = toolboxOpen
      if !aiPolishToastView.isHidden { bringSubviewToFront(aiPolishToastView) }
    }
  }

  private func updateAIPolishToast(_ notice: String?) {
    // 3.2.46: 请求中/结果/失败态由面板自己显示内容，顶部提示条不再叠一条。
    let store = keyboardContext.aiPolishStore
    guard let notice, !notice.isEmpty, !store.isShowingPanel else {
      aiPolishToastView.hide()
      return
    }
    aiPolishToastView.show(notice)
    bringSubviewToFront(aiPolishToastView)
  }

  /// 工具栏静态约束（不会发生变动）
  func createToolbarStaticConstraints() -> [NSLayoutConstraint] {
    return [
      toolbarView.topAnchor.constraint(equalTo: topAnchor),
      toolbarView.leadingAnchor.constraint(equalTo: leadingAnchor),
      toolbarView.trailingAnchor.constraint(equalTo: trailingAnchor)
    ]
  }

  /// 工具栏展开时动态约束
  func createToolbarExpandDynamicConstraints() -> [NSLayoutConstraint] {
    return [
      toolbarView.bottomAnchor.constraint(equalTo: bottomAnchor)
    ]
  }

  /// 工具栏收缩时动态约束
  func createToolbarCollapseDynamicConstraints() -> [NSLayoutConstraint] {
    return [
      primaryKeyboardView.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
      primaryKeyboardView.bottomAnchor.constraint(equalTo: bottomAnchor),
      primaryKeyboardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: glassSideInset),
      primaryKeyboardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -glassSideInset)
    ]
  }

  /// 无工具栏时约束
  func createNoToolbarConstraints() -> [NSLayoutConstraint] {
    return [
      primaryKeyboardView.topAnchor.constraint(equalTo: topAnchor),
      primaryKeyboardView.bottomAnchor.constraint(equalTo: bottomAnchor),
      primaryKeyboardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: glassSideInset),
      primaryKeyboardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -glassSideInset)
    ]
  }

  func combine() {
    // 3.2.43: AI 结果态覆盖整个键盘区域；提示条显示请求中/失败原因。
    keyboardContext.aiPolishStore.$phase
      .receive(on: DispatchQueue.main)
      .sink { [weak self] phase in self?.updateAIPolishOverlay(phase) }
      .store(in: &subscriptions)
    keyboardContext.aiPolishStore.$isPreparingRequest
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self else { return }
        self.updateAIPolishOverlay(self.keyboardContext.aiPolishStore.phase)
      }
      .store(in: &subscriptions)
    keyboardContext.aiPolishStore.$notice
      .receive(on: DispatchQueue.main)
      .sink { [weak self] notice in self?.updateAIPolishToast(notice) }
      .store(in: &subscriptions)

    // 豆包风格长按空格「移动光标」模式（3.2.7，IMG_1436）
    NotificationCenter.default.publisher(for: .hamsterDoubaoCursorMode)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in
        self?.setDoubaoCursorMode(($0.userInfo?["active"] as? Bool) ?? false)
      }
      .store(in: &subscriptions)

    // 在开启工具栏的状态下，根据候选状态调节候选栏区域大小
    if keyboardContext.enableToolbar {
      keyboardContext.$candidatesViewState
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
          guard let self = self else { return }
          guard candidateViewState != $0 else { return }
          setNeedsLayout()
        }
        .store(in: &subscriptions)
    }

    // 跟踪 UIUserInterfaceStyle 变化
    keyboardContext.$traitCollection
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in
        guard let self = self else { return }
        guard userInterfaceStyle != $0.userInterfaceStyle else { return }
        userInterfaceStyle = $0.userInterfaceStyle
        setupAppearance()
        if keyboardContext.enableToolbar {
          toolbarView.setNeedsLayout()
        }
        primaryKeyboardView.setNeedsLayout()
      }
      .store(in: &subscriptions)

    // 屏幕方向改变调整按键高度及按键内距
    keyboardContext.$interfaceOrientation
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in
        guard let self = self else { return }
        guard $0 != self.interfaceOrientation else { return }
        self.interfaceOrientation = $0
        self.primaryKeyboardView.setNeedsLayout()
        // 豆包风格横竖屏工具栏高度不同（56 / 44pt），候选栏收起时跟着改。
        if self.keyboardContext.isDoubaoStyleEnabled, self.candidateViewState.isCollapse() {
          self.toolbarHeightConstraint?.constant = self.keyboardContext.heightOfToolbar
        }
      }
      .store(in: &subscriptions)

    // iPad 浮动模式开启
    keyboardContext.$isKeyboardFloating
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in
        guard let self = self else { return }
        guard self.isKeyboardFloating != $0 else { return }
        self.isKeyboardFloating = $0
        self.primaryKeyboardView.setNeedsLayout()
      }
      .store(in: &subscriptions)

    // 跟踪键盘类型变化
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in
        guard let self = self else { return }
        guard $0 != currentKeyboardType else { return }
        currentKeyboardType = $0

        Logger.statistics.debug("KeyboardRootView keyboardType combine: \($0.yamlString)")

        guard let keyboardView = chooseKeyboard(keyboardType: $0) else {
          Logger.statistics.error("\($0.yamlString) cannot find keyboardView.")
          return
        }

        if keyboardContext.enableToolbar {
          // NSLayoutConstraint.deactivate(toolbarCollapseDynamicConstraints)
          toolbarCollapseDynamicConstraints.removeAll(keepingCapacity: true)
          toolbarExpandDynamicConstraints.removeAll(keepingCapacity: true)

          primaryKeyboardView.subviews.forEach { $0.removeFromSuperview() }
          primaryKeyboardView.removeFromSuperview()

          primaryKeyboardView = keyboardView
          addSubview(primaryKeyboardView)
          primaryKeyboardView.isHidden = keyboardContext.aiPolishStore.isShowingPanel
          if let toolbox = toolboxView { bringSubviewToFront(toolbox); primaryKeyboardView.isHidden = true }

          // 工具栏收缩时约束
          toolbarCollapseDynamicConstraints = createToolbarCollapseDynamicConstraints()

          // 工具栏展开时约束
          toolbarExpandDynamicConstraints = createToolbarExpandDynamicConstraints()

          NSLayoutConstraint.activate(toolbarCollapseDynamicConstraints)
        } else {
          NSLayoutConstraint.deactivate(constraints)
          primaryKeyboardView.removeFromSuperview()
          primaryKeyboardView = keyboardView
          addSubview(primaryKeyboardView)
          primaryKeyboardView.isHidden = keyboardContext.aiPolishStore.isShowingPanel
          if let toolbox = toolboxView { bringSubviewToFront(toolbox); primaryKeyboardView.isHidden = true }
          NSLayoutConstraint.activate(createNoToolbarConstraints())
        }
      }
      .store(in: &subscriptions)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // Logger.statistics.debug("KeyboardRootView: layoutSubviews()")

    // 检测候选栏状态是否发生变化
    guard candidateViewState != keyboardContext.candidatesViewState else { return }
    candidateViewState = keyboardContext.candidatesViewState

    // 候选栏收起
    if candidateViewState.isCollapse() {
      // 键盘显示
      toolbarHeightConstraint?.constant = keyboardContext.heightOfToolbar
      addSubview(primaryKeyboardView)
      NSLayoutConstraint.deactivate(toolbarExpandDynamicConstraints)
      NSLayoutConstraint.activate(toolbarCollapseDynamicConstraints)
    } else {
      // 键盘隐藏
      let toolbarHeight = primaryKeyboardView.bounds.height + keyboardContext.heightOfToolbar
      primaryKeyboardView.removeFromSuperview()

      toolbarHeightConstraint?.constant = toolbarHeight
      NSLayoutConstraint.deactivate(toolbarCollapseDynamicConstraints)
      NSLayoutConstraint.activate(toolbarExpandDynamicConstraints)
    }
  }

  /// 根据键盘类型选择键盘
  func chooseKeyboard(keyboardType: KeyboardType) -> UIView? {
//    // 从 cache 中获取键盘
//    if let tempKeyboardView = tempKeyboardViewCache[keyboardType] {
//      return tempKeyboardView
//    }

    // 生成临时键盘
    var tempKeyboardView: UIView? = nil
    // 豆包风格符号页（IMG_1424）：iPhone 非浮动时代替分类符号键盘。
    if keyboardContext.isDoubaoStyleEnabled, keyboardContext.deviceType == .phone, !keyboardContext.isKeyboardFloating {
      switch keyboardType {
      case .classifySymbolic, .classifySymbolicOfLight:
        let view = DoubaoSymbolKeyboard(keyboardContext: keyboardContext, actionHandler: actionHandler)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
      default: break
      }
    }
    switch keyboardType {
    case .numericNineGrid:
      tempKeyboardView = numericNineGridKeyboardView
    case .classifySymbolic:
      tempKeyboardView = classifySymbolicKeyboardView
    case .emojis:
      tempKeyboardView = emojisKeyboardView
    case .alphabetic, .numeric, .symbolic, .chinese, .chineseNumeric, .chineseSymbolic, .custom:
      tempKeyboardView = standerSystemKeyboard
    case .chineseNineGrid:
      tempKeyboardView = chineseNineGridKeyboardView
    default:
      // 注意：非临时键盘类型外的类型直接 return
      Logger.statistics.error("keyboardType: \(keyboardType.yamlString) not match tempKeyboardType")
      return nil
    }

    // 保存 cache
//    tempKeyboardViewCache[keyboardType] = tempKeyboardView
    return tempKeyboardView
  }
}
