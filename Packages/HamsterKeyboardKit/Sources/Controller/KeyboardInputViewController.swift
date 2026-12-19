//
//  KeyboardViewController.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2018-03-13.
//  Copyright © 2018-2023 Daniel Saidi. All rights reserved.
//

import Combine
import HamsterKit
import OSLog
import UIKit

/**
 This class extends `UIInputViewController` with KeyboardKit
 specific functionality.

 该类扩展了 `UIInputViewController` 的 KeyboardKit 特定功能。

 When you use KeyboardKit, simply inherit this class instead
 of `UIInputViewController` to extend your controller with a
 set of additional lifecycle functions, properties, services
 etc. such as ``viewWillSetupKeyboard()``, ``keyboardContext``
 and ``keyboardActionHandler``.

 当您使用 KeyboardKit 时，只需继承该类而非 `UIInputViewController` 类，
 即可使用一组附加的生命周期函数、属性、服务等来扩展您的控制器，
 例如 `viewWillSetupKeyboard()``、`keyboardContext`` 和 `keyboardActionHandler``。

 You may notice that KeyboardKit's own views use initializer
 parameters instead of environment objects. It's intentional,
 to better communicate the dependencies of each view.

 您可能会注意到，KeyboardKit 自己的视图使用初始化器参数而非环境对象。这是有意为之，以便更好地传达每个视图的依赖关系。
 */
open class KeyboardInputViewController: UIInputViewController, KeyboardController {
  // MARK: - View Controller Lifecycle ViewController 生命周期

  override open func viewDidLoad() {
    super.viewDidLoad()
    // 尽早设置（系统可能在首次显示前就读取）；viewWillAppear 里按最新配置再设一次。
    hasDictationKey = keyboardContext.isDoubaoStyleEnabled
    // setupInitialWidth()
    // setupLocaleObservation()
    // setupNextKeyboardBehavior()
    // KeyboardUrlOpener.shared.controller = self
    setupCombineRIMEInput()
    // 3.2.7：九宫格自动用 t9 方案，回到 26 键切回用户方案。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.syncRimeSchemaWithKeyboardType() }
      .store(in: &cancellables)
    // 豆包风格工具箱改了键盘高度 / 键盘类型（键盘本机设置）：重建键盘视图，新行高、新主键盘立刻生效。
    NotificationCenter.default.addObserver(forName: .hamsterDoubaoRebuildKeyboard, object: nil, queue: .main) { [weak self] _ in
      guard let self = self else { return }
      self.view.subviews.filter { $0 is KeyboardRootView }.forEach { $0.removeFromSuperview() }
      self.viewWillSetupKeyboard()
    }
  }

  override open func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // 弹出计时起点：显示弹出耗时开关开时，从这里算到引擎就绪。
    popupStartTime = CFAbsoluteTimeGetCurrent()
    setupRIME()
    // 每次弹出前同步重读组配置：文件没变就跳过（reload 里按 mtime 判断，约 28ms 省掉），
    // 只有变了才重读，液态玻璃开关等偏好以这次为准；setupRIME 里的异步重读不变（引擎启动那条路还用它）。
    keyboardContext.reloadHamsterConfiguration()
    // 3.2.39: 弹出时恢复上次缩回时记住的布局（首次安装无记录则保持默认中文九宫格）。
    // 放在建视图之前；若旧视图还在，keyboardTypePublished 也会触发候选栏重算约束。
    keyboardContext.restoreLastKeyboardTypeIfNeeded()
    // 触感：键盘出现时就按最新配置预热生成器，第一下按键不拖沓
    Self.configureKeyTapHaptics(keyboardContext.hamsterConfiguration)
    // 豆包风格自带「点击说话」：告诉系统本键盘有自己的语音键，Face ID 机型上系统就不在地球键右边再放听写麦克风
    // （Apple 文档 hasDictationKey；只影响系统那颗按钮，不需要麦克风权限、不联网）。
    hasDictationKey = keyboardContext.isDoubaoStyleEnabled
    viewWillSetupKeyboard()
    viewWillSyncWithContext()
    refreshPasteboardHintOnAppear()
    refreshAIPolishStateSoon()

    // fix: 屏幕边缘按键触摸延迟
    // https://stackoverflow.com/questions/39813245/touchesbeganwithevent-is-delayed-at-left-edge-of-screen
    // 注意：添加代码日志中会有警告
    // [Warning] Trying to set delaysTouchesBegan to NO on a system gate gesture recognizer - this is unsupported and will have undesired side effects
    // 如果后续有更好的解决方案，可以替换此方案
    view.window?.gestureRecognizers?.forEach {
      $0.delaysTouchesBegan = false
    }
  }

  override open func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    // 3.2.44: 让进行中的扩展取文完成光标回移，但不再触发后续请求。
    aiPolishCaptureSerial += 1
    // 3.2.46: 停止等待并让驱动器立即把光标移回原位。
    aiPolishCaptureDriver?.cancel()
    aiPolishCaptureDriver = nil
    aiPolishCaptureInFlight = false
    // 3.2.43: 键盘收起时取消在途 AI 请求并复位结果态，避免残留。
    keyboardContext.aiPolishStore.cancel()
    // 3.2.39: 键盘消失时记住当前布局，下次弹出恢复（豆包分支不碰）。
    keyboardContext.saveLastKeyboardTypeIfNeeded()
    // 3.2.7：键盘收起时把学到的词备份到组里（需要完全访问；内容没变不拷），
    // 重签后键盘扩展换了沙盒也能恢复。引擎此时空闲，LevelDB 文件是一致的。
    DispatchQueue.global(qos: .utility).async {
      FileManager.backupKeyboardUserDictionariesToAppGroup()
    }
  }

  /// 3.2.37: 键盘弹出时检查粘贴板：changeCount 变了且内容非空才在预测栏展示前四字。
  /// 只读 changeCount 不触发粘贴横幅；未变不读内容。豆包分支不碰。
  private func refreshPasteboardHintOnAppear() {
    guard !keyboardContext.isDoubaoStyleEnabled else { return }
    let pasteboard = UIPasteboard.general
    keyboardContext.pasteboardHintStore.refreshForKeyboardAppearance(
      changeCount: pasteboard.changeCount,
      hasFullAccess: hasFullAccess,
      readText: { pasteboard.string }
    )
  }

  override open func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    rebuildKeyboardIfReturnKeyTypeChanged()
    lastDoubaoHasText = nil
    refreshDoubaoReturnKeySoon()
    refreshAIPolishStateSoon()
    // 3.2.22: 键盘刚弹出时按光标前文播种九键下文预测（无前文则无预测）
    rimeContext.seedPredictionsFromDocumentContext(textDocumentProxy.documentContextBeforeInput)
    // 3.2.35: 英文布局同样按光标前文播种补全/下一个词预测（句首/空格后）。
    // 3.2.39: 播种前先记下已有前文签名，不把输入框里原有的旧词当成本次上屏学习。
    keyboardContext.englishSuggestionStore.primeLearningContext(textDocumentProxy.documentContextBeforeInput)
    refreshEnglishSuggestions()
    // 3.2.24: 弹出瞬间前文代理可能还没绑好、方案也可能没切完，稍后再
    // 补播一次（真机实测：即时播种赶不上，移动光标才有）。补播只在
    // 仍未组字时生效，已开始打字不打扰。
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
      guard let self = self else { return }
      self.rimeContext.seedPredictionsFromDocumentContext(self.textDocumentProxy.documentContextBeforeInput)
      self.refreshEnglishSuggestions()
    }
//    viewWillHandleDictationResult()
    #if DEBUG
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
      self?.applyDoubaoShotStateIfNeeded()
    }
    #endif
  }

  #if DEBUG
  /// 仅 Debug 构建（CI 模拟器对照截图用，Release/IPA 里不存在）：
  /// 截图宿主在输入框里放「⟦doubao-shot:命令,命令…⟧」，键盘读到后删掉这串字，再切到对应状态，方便逐层截图。
  /// 命令：numeric（数字九宫格）、numeric26（26 键数字层）、symbol（分类符号）、symbol26（26 键符号层）、
  /// shift、caps、english、input:拼音（逐键送 RIME）、press:字母（让该键显示按下+气泡）。
  /// 同一个键盘扩展进程里，截图命令正在执行的截止时间。viewDidAppear 有时连着来两次（深色时实测），
  /// 两次都在 deleteBackward 生效前读到同一串命令，导致「nihao」被输入两遍；执行期间一律忽略后来的调用。
  private static var doubaoShotBusyUntil = Date.distantPast

  private func applyDoubaoShotStateIfNeeded() {
    guard Date() >= Self.doubaoShotBusyUntil else { return }
    guard let before = textDocumentProxy.documentContextBeforeInput,
          let start = before.range(of: "⟦doubao-shot:"),
          let end = before.range(of: "⟧", range: start.upperBound ..< before.endIndex) else { return }
    let command = String(before[start.upperBound ..< end.lowerBound])
    let tokenLength = before[start.lowerBound ..< end.upperBound].count
    for _ in 0 ..< tokenLength { textDocumentProxy.deleteBackward() }
    var delay: Double = 0.3
    for part in command.split(separator: ",").map(String.init) {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        self?.applyDoubaoShotCommand(part)
      }
      delay += part.hasPrefix("input:") ? 1.5 : 0.6
    }
    Self.doubaoShotBusyUntil = Date().addingTimeInterval(delay + 2)
  }

  private func applyDoubaoShotCommand(_ part: String) {
    switch part {
    case "numeric": setKeyboardType(.numericNineGrid)
    case "numeric26": setKeyboardType(.chineseNumeric)
    case "symbol": setKeyboardType(.classifySymbolic)
    case "symbol26": setKeyboardType(.chineseSymbolic)
    case "shift": setKeyboardType(.chinese(.uppercased))
    case "caps": setKeyboardType(.chinese(.capsLocked))
    case "english": setKeyboardType(.alphabetic(.lowercased))
    case "ninegrid": setKeyboardType(.chineseNineGrid)
    case "chinese": setKeyboardType(.chinese(.lowercased))
    case "toolbox", "toolbox2":
      (view.subviews.first { $0 is KeyboardRootView } as? KeyboardRootView)?.showToolbox(page: part == "toolbox2" ? 1 : 0)
    default:
      if part.hasPrefix("height:"), let value = Double(part.dropFirst("height:".count)) {
        // 模拟「键盘调节」滑杆：写键盘本机设置并重建键盘视图（核对各层是否一起缩放）。
        DoubaoLocalSettings.setHeightScale(value, base: keyboardContext.hamsterConfiguration?.keyboard?.keyboardHeightScale ?? 1.0)
        NotificationCenter.default.post(name: .hamsterDoubaoRebuildKeyboard, object: nil)
        return
      }
      if part.hasPrefix("longpress:") {
        var target = String(part.dropFirst("longpress:".count))
        if target == "comma" { target = "," }
        if target == "at" { target = "@#" }
        if target == "space" {
          // 长按空格：进入移动光标模式（与真机长按到时同一入口）。
          keyboardActionHandler.handle(.press, on: .space)
          keyboardActionHandler.handle(.longPress, on: .space)
          return
        }
        func find(_ view: UIView) -> KeyboardButton? {
          if let button = view as? KeyboardButton, case .character(let char) = button.item.action, char.lowercased() == target { return button }
          if let button = view as? KeyboardButton, case .chineseNineGrid(let symbol) = button.item.action, symbol.char.lowercased() == target { return button }
          for sub in view.subviews { if let found = find(sub) { return found } }
          return nil
        }
        if let button = find(view) {
          button.updateButtonStyle(isPressed: true)
          _ = button.showDoubaoLongPressIfNeeded()
        }
        return
      }
      if part.hasPrefix("select:"), let index = Int(part.dropFirst("select:".count)) {
        // 选第 index 个候选上屏（覆盖安装后词库是否还在的测试用：造一条学习记录）。
        rimeContext.selectCandidate(index: index)
        return
      }
      if part.hasPrefix("input:") {
        // 先清空 RIME：键盘视图被重建时（深色截图实测）第二个控制器会再执行一次，不清空就会叠成「nihaonihao」。
        rimeContext.reset()
        for char in part.dropFirst("input:".count) { insertText(String(char)) }
      } else if part.hasPrefix("press:") {
        let target = String(part.dropFirst("press:".count))
        func find(_ view: UIView) -> KeyboardButton? {
          if let button = view as? KeyboardButton, case .character(let char) = button.item.action, char.lowercased() == target { return button }
          for sub in view.subviews { if let found = find(sub) { return found } }
          return nil
        }
        if let button = find(view) { button.updateButtonStyle(isPressed: true) }
      }
    }
  }
  #endif

  override open func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Logger.statistics.debug("KeyboardInputViewController: viewDidLayoutSubviews()")
    keyboardContext.syncAfterLayout(with: self)
  }

  override open func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    // Logger.statistics.info("controller traitCollectionDidChange()")
    super.traitCollectionDidChange(previousTraitCollection)
    viewWillSyncWithContext()
  }

  /// 内存回收
//  override open func didReceiveMemoryWarning() {
//    shutdownRIME()
//    setupRIME()
//  }

  // MARK: - Keyboard View Controller Lifecycle

  /**
   This function is called whenever the keyboard view must
   be created or updated.

   每当必须创建或更新键盘视图时，都会调用该函数。

   This will by default set up a ``KeyboardRootView`` as the
   main view, but you can override it to use a custom view.

   默认情况下，这将设置一个 "KeyboardRootView"（系统键盘）作为主视图，但你可以覆盖它以使用自定义视图。
   */

  open func viewWillSetupKeyboard() {
    layoutReturnKeyType = textDocumentProxy.returnKeyType ?? .default
    let keyboardRootView = KeyboardRootView(
      keyboardLayoutProvider: keyboardLayoutProvider,
      appearance: keyboardAppearance,
      actionHandler: keyboardActionHandler,
      keyboardContext: keyboardContext,
      calloutContext: calloutContext,
      rimeContext: rimeContext
    )
    // 3.2.43: AI 结果态的「替换 / 重新润色 / 取消」回调。
    keyboardRootView.onAIPolishReplace = { [weak self] in self?.applyAIPolishReplacement() }
    keyboardRootView.onAIPolishRetry = { [weak self] in self?.retryAIPolish() }
    keyboardRootView.onAIPolishCancel = { [weak self] in self?.cancelAIPolish() }

    // 设置键盘的View
    keyboardRootView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(keyboardRootView)
    NSLayoutConstraint.activate([
      keyboardRootView.topAnchor.constraint(equalTo: view.topAnchor),
      keyboardRootView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      keyboardRootView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      keyboardRootView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])

  }

  deinit {
    view.subviews.forEach { $0.removeFromSuperview() }
  }

  /// 键盘布局建好时输入框的 returnKeyType（回车键文字/颜色据此决定）。
  private var layoutReturnKeyType: UIReturnKeyType = .default

  /// 回车键要随输入框 returnKeyType 变化（发送/搜索/前往/完成…，普通换行为灰色「换行」）。
  /// 有时键盘建好时宿主还没把 returnKeyType 交过来（模拟器首次弹出实测拿到的是 default），
  /// 或者键盘没收起就换到了另一个输入框：发现和建好时不一样就重建一次键盘视图。没输入拼音时才重建，不打断正在输入的内容。
  private func rebuildKeyboardIfReturnKeyTypeChanged() {
    let current = textDocumentProxy.returnKeyType ?? .default
    guard current != layoutReturnKeyType, rimeContext.userInputKey.isEmpty else { return }
    guard view.subviews.contains(where: { $0 is KeyboardRootView }) else { return }
    view.subviews.filter { $0 is KeyboardRootView }.forEach { $0.removeFromSuperview() }
    viewWillSetupKeyboard()
  }

  /**
   This function is called whenever the controller must be
   synced with its ``keyboardContext``.

   每当 controller 必须与其 ``keyboardContext`` 同步时，就会调用此函数。

   This will by default sync with keyboard contexts if the
   ``isContextSyncEnabled`` is `true`. You can override it
   to customize syncing or sync with more contexts.

   如果 ``isContextSyncEnabled`` 为 `true`，默认情况下将与 KeyboardContext 同步。
   你可以覆盖它以自定义同步或与更多上下文同步。
   */
  open func viewWillSyncWithContext() {
    keyboardContext.sync(with: self)
    keyboardTextContext.sync(with: self)
  }

  // MARK: - Combine

  var cancellables = Set<AnyCancellable>()

  // MARK: - Properties

  /**
   The original text document proxy that was used to start
   the keyboard extension.

   用于启动键盘扩展程序的原生文本文档代理。

   This stays the same even if a ``textInputProxy`` is set,
   which makes ``textDocumentProxy`` return the custom one
   instead of the original one.

   即使设置了 ``textInputProxy`` 也不会改变，这将使 ``textDocumentProxy`` 返回自定义的文档，而不是原始文档。
   */
  open var mainTextDocumentProxy: UITextDocumentProxy {
    super.textDocumentProxy
  }

  /**
   The text document proxy to use, which can either be the
   original text input proxy or the ``textInputProxy``, if
   it is set to a custom value.

   要使用的 document proxy，可以是原生的文本输入代理，也可以是 ``textInputProxy``（如果设置为自定义值）。
   */
  override open var textDocumentProxy: UITextDocumentProxy {
//    textInputProxy ?? mainTextDocumentProxy
    mainTextDocumentProxy
  }

  /**
   A custom text input proxy to which text can be routed.

   自定义文本输入代理，可将文本传送到该代理。

   Setting the property makes ``textDocumentProxy`` return
   the custom proxy instead of the original one.

   设置该属性可使 ``textDocumentProxy`` 返回自定义代理，而不是原始代理。
   */
//  public var textInputProxy: TextInputProxy? {
//    didSet { viewWillSyncWithContext() }
//  }

  // MARK: - Observables

  /**
   The default, observable autocomplete context.

   默认的、可观察的自动完成上下文。

   This context is used as global state for the keyboard's
   autocomplete, e.g. the current suggestions.

   该上下文用作键盘自动完成的全局状态，例如当前建议。
   */
  public lazy var autocompleteContext = AutocompleteContext()

  /**
   The default, observable callout context.

   默认的可观察呼出上下文。

   This is used as global state for the callouts that show
   the currently typed character.

   这将作为显示当前键入字符的呼出的全局状态。
   */
  public lazy var calloutContext = KeyboardCalloutContext(
    action: ActionCalloutContext(
      actionHandler: keyboardActionHandler,
      actionProvider: calloutActionProvider
    ),
    input: InputCalloutContext(
      isEnabled: UIDevice.current.userInterfaceIdiom == .phone)
  )

  /**
   The default, observable dictation context.

   默认的, 可观测听写上下文。

   This is used as global dictation state and will be used
   to communicate between an app and its keyboard.

   这是全局听写状态，将用于应用程序与其键盘之间的通信。
   */
  // public lazy var dictationContext = DictationContext()

  /**
   The default, observable keyboard context.

   默认的, 可观察键盘上下文。

   This is used as global state for the keyboard's overall
   state and configuration like locale, device, screen etc.

   这是键盘整体状态和配置（如本地、设备、屏幕等）的全局状态。
   */
  public lazy var keyboardContext = KeyboardContext(controller: self)

  /**
   The default, observable feedback settings.

   默认的，可观察的反馈设置。

   This property is used as a global configuration for the
   keyboard's feedback, e.g. audio and haptic feedback.

   该属性用作键盘反馈（如音频和触觉反馈）的全局配置。
   */
  public lazy var keyboardFeedbackSettings: KeyboardFeedbackSettings = Self.makeFeedbackSettings(from: keyboardContext.hamsterConfiguration)

  /**
   中文标点是否用全角（偏好，每次键盘出现时从组配置重读；默认 true）。
   供 insertSymbolChar 读：关时中文数字/符号层的标点直接上屏（半角）。
   */
  private var fullShapePunctuation = true

  /// 本次键盘弹出的计时起点（viewWillAppear 里记，供弹出耗时调试显示用）。
  private var popupStartTime: CFAbsoluteTime = 0

  /// 弹出耗时提示 label（调试开关开时才创建，3 秒后自动消失）。
  private var latencyToastLabel: UILabel?

  /**
   按给定配置生成触感与按键音设置。
   */
  private static func makeFeedbackSettings(from configuration: HamsterConfiguration?) -> KeyboardFeedbackSettings {
    let enableAudio = configuration?.keyboard?.enableKeySounds ?? false
    let enableHaptic = configuration?.keyboard?.enableHapticFeedback ?? false
    let hapticFeedbackIntensity = configuration?.keyboard?.hapticFeedbackIntensity ?? 3
    let hapticFeedback = HapticIntensity(rawValue: hapticFeedbackIntensity)?.hapticFeedback() ?? .mediumImpact
    return KeyboardFeedbackSettings(
      audioConfiguration: enableAudio ? .enabled : .noFeedback,
      hapticConfiguration: enableHaptic ? .init(
        tap: hapticFeedback,
        doubleTap: hapticFeedback,
        longPress: hapticFeedback,
        longPressOnSpace: hapticFeedback,
        repeat: .selectionChanged
      ) : .noFeedback
    )
  }

  /**
   按给定配置更新触感与按键音。keyboardFeedbackSettings 是 class，
   feedbackHandler 持有同一对象，直接改它的属性即生效，不用重建 handler。
   */
  private func applyFeedbackSettings(_ configuration: HamsterConfiguration?) {
    let fresh = Self.makeFeedbackSettings(from: configuration)
    keyboardFeedbackSettings.audioConfiguration = fresh.audioConfiguration
    keyboardFeedbackSettings.hapticConfiguration = fresh.hapticConfiguration
    Self.configureKeyTapHaptics(configuration)
  }

  /// 按配置开关/强度设置 KeyTapHaptics，开着时顺便预热。
  private static func configureKeyTapHaptics(_ configuration: HamsterConfiguration?) {
    KeyTapHaptics.shared.configure(
      enabled: configuration?.keyboard?.enableHapticFeedback ?? false,
      level: configuration?.keyboard?.hapticFeedbackIntensity ?? 3
    )
  }

  /**
   每次键盘出现时应用偏好：候选个数、触感、标点全/半角、emoji。
   在选方案之后调（emoji 是 RIME 运行时选项，须有 session 才生效）。
   */
  private func applyKeyboardPreferences(_ configuration: HamsterConfiguration?) async {
    if let maximumNumberOfCandidateWords = configuration?.rime?.maximumNumberOfCandidateWords {
      await rimeContext.setMaximumNumberOfCandidateWords(maximumNumberOfCandidateWords)
    }
    let fullShape = configuration?.rime?.fullShapePunctuation ?? true
    let emojiEnabled = configuration?.rime?.emojiCandidateEnabled ?? true
    rimeContext.setEmojiCandidateEnabled(emojiEnabled)
    await MainActor.run {
      self.fullShapePunctuation = fullShape
      self.applyFeedbackSettings(configuration)
    }
  }

  /**
   The default, observable keyboard text context.

   默认的、可观察到的键盘文本上下文。

   This is used as global state to let you observe text in
   the ``textDocumentProxy``.

   这将作为全局状态，让您观察 ``textDocumentProxy`` 中的文本。
   */
  public lazy var keyboardTextContext = KeyboardTextContext()

  // MARK: - Services

  /**
   The autocomplete provider that is used to provide users
   with autocomplete suggestions.

   用于向用户提供自动完成建议的自动完成 provider。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var autocompleteProvider: AutocompleteProvider = DisabledAutocompleteProvider()

  /**
   The callout action provider that is used to provide the
   keyboard with secondary callout actions.

   用于为键盘提供辅助呼出操作的呼出操作 provider。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var calloutActionProvider: CalloutActionProvider = StandardCalloutActionProvider(
    keyboardContext: keyboardContext
  ) {
    didSet { refreshProperties() }
  }

  /**
   The input set provider that is used to define the input
   keys of the keyboard.

   输入集提供程序，用于定义键盘的输入键。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var inputSetProvider: InputSetProvider = StandardInputSetProvider(
    keyboardContext: keyboardContext
  ) {
    didSet { refreshProperties() }
  }

  /**
   The action handler that will be used by the keyboard to
   handle keyboard actions.

   用于处理按键 action 的 action 处理程序。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardActionHandler: KeyboardActionHandler = StandardKeyboardActionHandler(
    controller: self,
    keyboardContext: keyboardContext,
    rimeContext: rimeContext,
    keyboardBehavior: keyboardBehavior,
    autocompleteContext: autocompleteContext,
    keyboardFeedbackHandler: keyboardFeedbackHandler,
    spaceDragGestureHandler: SpaceCursorDragGestureHandler(
      feedbackHandler: keyboardFeedbackHandler,
      sensitivity: .custom(points: keyboardContext.hamsterConfiguration?.swipe?.spaceDragSensitivity ?? 5),
      action: { [weak self] in
        guard let self = self else { return }
        let offset = self.textDocumentProxy.spaceDragOffset(for: $0)
        self.adjustTextPosition(byCharacterOffset: offset ?? $0)
      }
    )
  ) {
    didSet { refreshProperties() }
  }

  /**
   The appearance that is used to customize the keyboard's
   design, such as its colors, fonts etc.

   用于自定义键盘的外观，如颜色、字体等。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardAppearance: KeyboardAppearance = StandardKeyboardAppearance(keyboardContext: keyboardContext)

  /**
   The behavior that is used to determine how the keyboard
   should behave when certain things happen.

   用于确定在某些事情发生时键盘应表现的行为。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardBehavior: KeyboardBehavior = StandardKeyboardBehavior(keyboardContext: keyboardContext)

  /**
   The feedback handler that is used to trigger haptic and
   audio feedback.

   用于触发触觉和音频反馈的反馈处理程序。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardFeedbackHandler: KeyboardFeedbackHandler = StandardKeyboardFeedbackHandler(settings: keyboardFeedbackSettings)

  /**
   This keyboard layout provider that is used to setup the
   complete set of keys and their layout.

   此键盘布局 provider 用于设置整套键盘按键及其布局。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardLayoutProvider: KeyboardLayoutProvider = StandardKeyboardLayoutProvider(
    keyboardContext: keyboardContext,
    inputSetProvider: inputSetProvider
  )

  /**
   RIME 引擎上下文
   */
  public lazy var rimeContext = RimeContext()

  // MARK: - Text And Selection, Implementations UITextInputDelegate

  /// 当文档中的选择即将发生变化时，通知输入委托。
  override open func selectionWillChange(_ textInput: UITextInput?) {
    super.selectionWillChange(textInput)
    // 3.2.44: AI 扩展取文期间的光标移动是内部探测，不重置自动补全状态。
    if isAIPolishCapturingContext { return }
    resetAutocomplete()
  }

  /// 当文档中的选择发生变化时，通知输入委托。
  override open func selectionDidChange(_ textInput: UITextInput?) {
    super.selectionDidChange(textInput)
    // 3.2.46: 先唤醒正在等宿主刷新前文的扩展取文驱动器，再决定是否跳过副作用。
    notifyAIPolishCaptureObservers()
    // 3.2.44: AI 扩展取文/替换校验期间的光标移动是内部探测，不触发清联想/重播种等副作用。
    if isAIPolishCapturingContext { return }
    resetAutocomplete()
    // 3.2.18: 光标移动后英文联想清空（下一次文本变化时按新位置重算）。
    keyboardContext.englishSuggestionStore.clear()
    // 3.2.39: 光标移动后的前文只作基线，不触发学习。
    keyboardContext.englishSuggestionStore.primeLearningContext(textDocumentProxy.documentContextBeforeInput)
    refreshDoubaoReturnKeySoon()
    // 3.2.43: 选区/光标变化后刷新 AI 键可用状态。
    refreshAIPolishStateSoon()
    // 3.2.22: 光标落到新位置后，按新位置的前文重播种九键下文预测
    rimeContext.seedPredictionsFromDocumentContext(textDocumentProxy.documentContextBeforeInput)
  }

  /// 当 Document 中的 text 即将发生变化时，通知输入委托。
  /// - parameters:
  ///   * textInput: 采用 UITextInput 协议的文档实例。
  override open func textWillChange(_ textInput: UITextInput?) {
    super.textWillChange(textInput)

    // fix: 键盘跟随环境显示数字键盘
    if let keyboardType = textDocumentProxy.keyboardType, keyboardType.isNumberType {
      keyboardContext.setKeyboardType(.numericNineGrid)
    }

    if keyboardContext.textDocumentProxy === textDocumentProxy { return }
    keyboardContext.textDocumentProxy = textDocumentProxy
  }

  /// 当 Document 中的 text 发生变化时，通知输入委托。
  /// - parameters:
  ///   * textInput: 采用 UITextInput 协议的文档实例。
  override open func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    // 3.2.46: 部分宿主移动光标也会回调 textDidChange，先唤醒取文驱动器；
    // 探测期间不按中间光标位置刷新联想/预测，避免副作用。
    notifyAIPolishCaptureObservers()
    if isAIPolishCapturingContext { return }
//    performAutocomplete()
//    performTextContextSync()
//    tryChangeToPreferredKeyboardTypeAfterTextDidChange()

    // fix: 输出栏点击右侧x形按钮后, 输入法候选栏内容没有跟随输入栏一同清空
    if !self.textDocumentProxy.hasText {
      self.rimeContext.reset()
    }

    // 换了输入框（returnKeyType 变了）时刷新回车键
    rebuildKeyboardIfReturnKeyTypeChanged()
    refreshDoubaoReturnKeySoon()
    // 3.2.43: 文本变化后刷新 AI 键可用状态（可见字符数 > 10 才可用）。
    refreshAIPolishStateSoon()

    // 3.2.18: 英文联想按最新文本重算
    refreshEnglishSuggestions()

    // 3.2.22: 文本变化后按光标前文重播种九键下文预测（组字中自动跳过；
    // 本键盘自己的上屏也会走到这里，播种结果与上屏刷新一致、无副作用）
    rimeContext.seedPredictionsFromDocumentContext(textDocumentProxy.documentContextBeforeInput)
  }

  /// 3.2.18: 英文（字母）布局的前端联想：文本变化后按光标前文重算；
  /// 非字母布局下保持清空（该组件只在字母布局活动，中文候选流不受影响）。
  func refreshEnglishSuggestions() {
    if keyboardContext.keyboardType.isAlphabetic {
      keyboardContext.englishSuggestionStore.update(
        contextBeforeInput: textDocumentProxy.documentContextBeforeInput,
        contextAfterInput: textDocumentProxy.documentContextAfterInput)
    } else {
      keyboardContext.englishSuggestionStore.clear()
    }
  }

  /// 3.2.31: 字母布局经 textDocumentProxy 直接插入/删除后，真机不会回调
  /// textDidChange（它只在外部改文、移动光标等时来），所以输入路径必须自己
  /// 触发英文联想重算；代理里的文本要等一拍才更新，放到下一轮主线程再读。
  func scheduleEnglishSuggestionsRefresh() {
    guard keyboardContext.keyboardType.isAlphabetic else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.refreshEnglishSuggestions()
    }
  }

  /// 豆包风格：输入框有无文字决定发送/搜索等蓝色回车键是否显示为灰色（App Store as3）。
  /// 只用 textDocumentProxy.hasText，不需要完全访问。插入/删除后代理里的文字要等一拍才更新，所以放到下一轮主线程。
  func refreshDoubaoReturnKeySoon() {
    guard keyboardContext.isDoubaoStyleEnabled else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      guard let self = self else { return }
      let hasText = self.textDocumentProxy.hasText
      guard hasText != self.lastDoubaoHasText else { return }
      self.lastDoubaoHasText = hasText
      func walk(_ view: UIView) {
        if let button = view as? KeyboardButton {
          if case .primary = button.item.action { button.refreshButtonStyle() }
          return
        }
        view.subviews.forEach(walk)
      }
      walk(self.view)
    }
  }

  private var lastDoubaoHasText: Bool?

  // MARK: - AI 润色（3.2.43，3.2.44 扩展取文，3.2.45 选区优先）

  private var aiPolishCaptureSerial = 0
  private var aiPolishCaptureInFlight = false
  private var isAIPolishCapturingContext: Bool { aiPolishCaptureInFlight }
  private var aiPolishCaptureDriver: AIPolishBackwardCaptureDriver?
  private var aiPolishSelectionObservers: [Int: () -> Void] = [:]
  private var aiPolishSelectionObserverSerial = 0

  /// 文本/选区/按键动作后刷新 AI 键可用状态（下一轮主线程读代理最新文本）。
  /// 3.2.45: 一并读 selectedText，有选区时按选区长度判定启用。
  func refreshAIPolishStateSoon() {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let proxy = self.textDocumentProxy
      self.keyboardContext.aiPolishStore.refreshAvailability(
        hasFullAccess: self.hasFullAccess,
        before: proxy.documentContextBeforeInput,
        after: proxy.documentContextAfterInput,
        selectedText: proxy.selectedText)
    }
  }

  /// 3.2.46: 唤醒正在等待宿主刷新前文的取文驱动器（selectionDidChange / textDidChange 都调）。
  private func notifyAIPolishCaptureObservers() {
    guard !aiPolishSelectionObservers.isEmpty else { return }
    let handlers = Array(aiPolishSelectionObservers.values)
    handlers.forEach { $0() }
  }

  /// 3.2.46: 部分宿主 App 的 documentContextBeforeInput 只返回光标前最后一句/段。
  /// 用 AIPolishBackwardCaptureDriver 向左分段移动光标，等宿主真正刷新前文后再读下一段，
  /// 再把光标原路移回；步进/超时/回移的细节与单测都在 AIPolishLogic.swift 里。
  private func captureExtendedContextBeforeCursor(
    completion: @escaping (AIPolishBackwardCaptureDriver.Result) -> Void
  ) {
    guard !aiPolishCaptureInFlight else { return }
    let before = textDocumentProxy.documentContextBeforeInput ?? ""
    guard !before.isEmpty else {
      completion(AIPolishBackwardCaptureDriver.Result(captured: "", restoreOffset: 0, cursorRestored: true))
      return
    }

    aiPolishCaptureSerial += 1
    let serial = aiPolishCaptureSerial
    aiPolishCaptureInFlight = true

    let environment = AIPolishBackwardCaptureDriver.Environment(
      readBefore: { [weak self] in self?.textDocumentProxy.documentContextBeforeInput },
      readAfter: { [weak self] in self?.textDocumentProxy.documentContextAfterInput },
      adjust: { [weak self] offset in
        self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
      },
      observeSelectionChange: { [weak self] handler in
        guard let self else { return {} }
        self.aiPolishSelectionObserverSerial += 1
        let token = self.aiPolishSelectionObserverSerial
        self.aiPolishSelectionObservers[token] = handler
        return { [weak self] in
          self?.aiPolishSelectionObservers.removeValue(forKey: token)
        }
      },
      scheduleAfter: { delay, block in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
      },
      now: { ProcessInfo.processInfo.systemUptime }
    )
    // 3.2.48: 回移分步可观测——每一步调整都记日志，便于真机确认没有被宿主截断。
    var options = AIPolishBackwardCaptureDriver.Options()
    options.onRestoreStep = { step in
      Logger.statistics.info("AI polish cursor restore step +\(step)")
    }
    let driver = AIPolishBackwardCaptureDriver(environment: environment, options: options)
    aiPolishCaptureDriver = driver
    driver.start { [weak self] result in
      Logger.statistics.info("AI polish capture finished: captured=\(result.captured.count) restoreOffset=\(result.restoreOffset) cursorRestored=\(result.cursorRestored) captureIncomplete=\(result.captureIncomplete)")
      guard let self else { return }
      if self.aiPolishCaptureDriver === driver { self.aiPolishCaptureDriver = nil }
      if self.aiPolishCaptureInFlight { self.aiPolishCaptureInFlight = false }
      guard serial == self.aiPolishCaptureSerial else { return }
      completion(result)
    }
  }

  /// 点击 AI 键：有选区优先润色选区（直读 selectedText，绝不向左扩展取文），
  /// 无选区时取光标前可见文本（必要时向左扩展跨句取文）送 Workers。
  func performAIPolishRequest() {
    let store = keyboardContext.aiPolishStore
    guard !aiPolishCaptureInFlight else { return }
    let selection = textDocumentProxy.selectedText ?? ""
    switch AIPolishLogic.target(forSelectedText: selection) {
    case .selection:
      performAIPolishSelectionRequest(selection: selection, store: store)
      return
    case .full:
      break
    }
    let before = textDocumentProxy.documentContextBeforeInput ?? ""
    let after = textDocumentProxy.documentContextAfterInput ?? ""
    store.refreshAvailability(hasFullAccess: hasFullAccess, before: before, after: after, selectedText: nil)
    guard let url = AIPolishConfig.workersURL() else {
      store.showFailure(reason: aiPolishAddressFailureReason())
      return
    }
    guard store.isEnabled else { return }
    guard !before.isEmpty else {
      store.showFailure(reason: "光标前没有可润色的文字，请把光标移到要润色的文字后面")
      return
    }
    let token = AIPolishConfig.token()
    // 3.2.46: 点 AI 后立刻盖住按键区显示居中「正在润色…」，取文完成再发请求。
    store.beginPreparing()
    captureExtendedContextBeforeCursor { [weak self] result in
      guard let self else { return }
      store.endPreparing()
      guard case .idle = store.phase else { return }
      guard result.cursorRestored else {
        store.showFailure(reason: "光标位置恢复失败，已取消润色，请重试")
        return
      }
      guard !result.captureIncomplete else {
        store.showFailure(reason: "读取完整前文失败（输入法未响应或超时），请重试")
        return
      }
      let captured = result.captured
      let currentAfter = self.textDocumentProxy.documentContextAfterInput ?? ""
      store.refreshAvailability(
        hasFullAccess: self.hasFullAccess,
        before: captured,
        after: currentAfter,
        selectedText: nil)
      guard store.isEnabled else { return }
      guard !captured.isEmpty else {
        store.showFailure(reason: "光标前没有可润色的文字，请把光标移到要润色的文字后面")
        return
      }
      store.request(original: captured, url: url, token: token, target: .full)
    }
  }

  /// 3.2.46: 地址未填与地址不合法给不同的人话原因。
  private func aiPolishAddressFailureReason() -> String {
    let raw = AIPolishConfig.workersURLString()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if raw.isEmpty {
      return AIPolishError.notConfigured.errorDescription ?? "未填写 AI 润色地址"
    }
    return AIPolishError.invalidAddress.errorDescription ?? "AI 润色地址不合法"
  }

  /// 3.2.45: 选区模式请求：原文就是 selectedText 本身，不移动光标、不读前后文。
  /// 超过 2000 字明确拒绝，不截断（替换范围必须与发送原文严格一致）。
  private func performAIPolishSelectionRequest(selection: String, store: AIPolishStore) {
    store.refreshAvailability(
      hasFullAccess: hasFullAccess,
      before: nil,
      after: nil,
      selectedText: selection)
    guard let url = AIPolishConfig.workersURL() else {
      store.showFailure(reason: aiPolishAddressFailureReason())
      return
    }
    guard store.isEnabled else { return }
    guard AIPolishLogic.isSelectionWithinLimit(selection) else {
      store.showFailure(
        reason: "选区超过 \(AIPolishLogic.maximumContextLength) 字，无法润色，请缩短选区后重试")
      return
    }
    let token = AIPolishConfig.token()
    store.request(original: selection, url: url, token: token, target: .selection)
  }

  /// 结果态「替换」：按结果态记录的模式分支。
  /// 全文模式用同一套扩展取文重新读当前光标前文，与发送时原文完全一致才替换；
  /// 选区模式重读 selectedText 与原文全等才 insertText 覆盖选区，否则放弃（不回退全文）。
  func applyAIPolishReplacement() {
    let store = keyboardContext.aiPolishStore
    guard store.isShowingResult, !aiPolishCaptureInFlight else { return }
    if store.resultTarget == .selection {
      applyAIPolishSelectionReplacement(store: store)
      return
    }
    captureExtendedContextBeforeCursor { [weak self] result in
      guard let self else { return }
      guard result.cursorRestored else {
        if store.isShowingResult {
          store.abandonReplacement(notice: "光标位置恢复失败，已放弃替换")
          self.refreshAIPolishStateSoon()
        }
        return
      }
      guard !result.captureIncomplete else {
        if store.isShowingResult {
          store.abandonReplacement(notice: "读取完整前文失败，已放弃替换，请重试")
          self.refreshAIPolishStateSoon()
        }
        return
      }
      if let replacement = store.replacement(currentBeforeInput: result.captured) {
        self.textDocumentProxy.deleteBackward(times: replacement.original.count)
        self.textDocumentProxy.insertText(replacement.polished)
        store.finishReplacement()
        self.scheduleEnglishSuggestionsRefresh()
        self.refreshAIPolishStateSoon()
      } else if store.isShowingResult {
        store.abandonReplacement(notice: "原文已变化，已放弃替换")
        self.refreshAIPolishStateSoon()
      }
    }
  }

  /// 3.2.45: 选区模式替换：重读选区与原文全等才直接 insertText（覆盖选区，不做 deleteBackward）。
  /// 选区变化/清空则放弃并提示，绝不回退到全文模式。
  private func applyAIPolishSelectionReplacement(store: AIPolishStore) {
    let currentSelection = textDocumentProxy.selectedText
    if let replacement = store.replacement(currentSelection: currentSelection) {
      textDocumentProxy.insertText(replacement.polished)
      store.finishReplacement()
      scheduleEnglishSuggestionsRefresh()
      refreshAIPolishStateSoon()
    } else if store.isShowingResult {
      store.abandonReplacement(notice: "原文已变化，已放弃替换")
      refreshAIPolishStateSoon()
    }
  }

  /// 结果态「重新润色」：对原文重发（不对结果二次润色）。
  func retryAIPolish() {
    keyboardContext.aiPolishStore.retry()
  }

  /// 结果态/润色中/失败态「取消」：中止取文与在途请求，恢复按键区，不残留面板。
  func cancelAIPolish() {
    aiPolishCaptureSerial += 1
    aiPolishCaptureDriver?.cancel()
    aiPolishCaptureDriver = nil
    aiPolishCaptureInFlight = false
    keyboardContext.aiPolishStore.cancel()
    refreshAIPolishStateSoon()
  }

  // MARK: - Implementations KeyboardController

  open func adjustTextPosition(byCharacterOffset offset: Int) {
    textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
  }

  open func deleteBackward() {
    // 3.2.37: 开始打字/退格时粘贴板提示让位。
    keyboardContext.pasteboardHintStore.dismissHint()
    // 3.2.19: 预测展示中退格——先撤预测（正被删的很可能就是预测所依据的上屏词）
    if !rimeContext.predictionCandidates.isEmpty {
      rimeContext.clearPredictions()
      rimeContext.suggestions = []
      rimeContext.lastCommittedForPrediction = nil
    }
    guard !rimeContext.userInputKey.isEmpty else {
      // 获取光标前后上下文，用于删除需要光标居中的符号
      let beforeInput = self.textDocumentProxy.documentContextBeforeInput ?? ""
      let afterInput = self.textDocumentProxy.documentContextAfterInput ?? ""
      let text = String(beforeInput.suffix(1) + afterInput.prefix(1))
      // 光标可以居中的符号，需要成对删除
      if keyboardContext.cursorBackOfSymbols(key: text) {
        self.textDocumentProxy.adjustTextPosition(byCharacterOffset: 1)
        self.textDocumentProxy.deleteBackward(times: 2)
      } else {
        textDocumentProxy.deleteBackward(range: keyboardBehavior.backspaceRange)
      }
      scheduleEnglishSuggestionsRefresh()
      return
    }

    // 拼音九宫格处理
    if keyboardContext.keyboardType.isChineseNineGrid {
      if let selectCandidatePinyin = rimeContext.selectCandidatePinyin {
        if let t9pinyin = pinyinToT9Mapping[selectCandidatePinyin.0] {
          let handled = rimeContext.tryHandleReplaceInputTexts(t9pinyin, startPos: selectCandidatePinyin.1, count: selectCandidatePinyin.2)
          Logger.statistics.info("change input text handled: \(handled)")
        }
        rimeContext.selectCandidatePinyin = nil
        return
      }
    }

    // 非九宫格处理
    rimeContext.deleteBackward()
  }

  open func deleteBackward(times: Int) {
    keyboardContext.pasteboardHintStore.dismissHint()
    textDocumentProxy.deleteBackward(times: times)
    scheduleEnglishSuggestionsRefresh()
  }

  open func insertSymbol(_ symbol: Symbol) {
    keyboardContext.pasteboardHintStore.dismissHint()
    // 检测是否需要顶字上屏
    if !rimeContext.userInputKey.isEmpty {
      // 内嵌模式需要先清空
      if keyboardContext.enableEmbeddedInputMode {
        self.textDocumentProxy.setMarkedText("", selectedRange: NSMakeRange(0, 0))
      }
      // fix: 内嵌模式问题
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { [weak self] in
        guard let self = self else { return }
        // 顶码上屏
        if keyboardContext.swipePaging {
          if let firstCandidate = self.rimeContext.suggestions.first {
            self.textDocumentProxy.insertText(firstCandidate.text)
          }
        } else {
          if let commit = self.rimeContext.rimeContext?.commitTextPreview {
            self.textDocumentProxy.insertText(commit)
          }
        }
        self.rimeContext.reset()
        self.insertSymbolChar(symbol.char)
      }
      return
    }

    self.insertSymbolChar(symbol.char)
  }

  /// 上屏一个符号键的字符。
  /// 中文数字/符号层（chineseNumeric / chineseSymbolic）上，单个 ASCII 标点
  /// 先走 RIME 全角转换（- / $ @ . 等按方案标点表转全角）；数字 0-9、字母、
  /// 非 ASCII 字符、英文层一律直接上屏。RIME 没接住时回落直接上屏。
  /// 注：中/英切换只改 RIME asciiMode，asciiMode 下标点转换器自动用半角，
  /// 所以英文模式走同一条路结果仍是半角。
  /// 偏好“中文标点用全角”关时跳过 RIME 转换，直接上屏（始终半角）。
  private func insertSymbolChar(_ char: String) {
    if fullShapePunctuation,
       keyboardContext.keyboardType == .chineseNumeric || keyboardContext.keyboardType == .chineseSymbolic,
       char.count == 1,
       let scalar = char.unicodeScalars.first,
       scalar.value < 128,
       CharacterSet.punctuationCharacters.contains(scalar) {
      if rimeContext.tryHandleInputText(char) { return }
    }
    self.insertTextPatch(char)
  }

  /// 快捷格式输入（3.2.5，默认关）：中文与数字/英文相邻时在中间补一个空格。
  /// 只看光标前一个字符与将要上屏的第一个字符：汉字→字母数字、字母数字→汉字 时返回 " "。
  func autoSpacePrefix(for text: String) -> String {
    guard keyboardContext.hamsterConfiguration?.keyboard?.autoSpaceBetweenCJKAndAlnum == true,
          let first = text.unicodeScalars.first,
          let last = textDocumentProxy.documentContextBeforeInput?.unicodeScalars.last
    else { return "" }
    func isCJK(_ s: Unicode.Scalar) -> Bool {
      switch s.value {
      case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F: return true
      default: return false
      }
    }
    func isAlnum(_ s: Unicode.Scalar) -> Bool {
      s.isASCII && CharacterSet.alphanumerics.contains(s)
    }
    if (isCJK(last) && isAlnum(first)) || (isAlnum(last) && isCJK(first)) {
      return " "
    }
    return ""
  }

  open func insertText(_ text: String) {
    keyboardContext.pasteboardHintStore.dismissHint()
    if keyboardContext.keyboardType.isAlphabetic {
      learnEnglishWordIfWhitespace(text)
      textDocumentProxy.insertText(autoSpacePrefix(for: text) + text)
      scheduleEnglishSuggestionsRefresh()
      return
    }

    // 字母输入模式，不经过 rime 引擎
    // if rimeContext.asciiMode {
    //  textDocumentProxy.insertText(text)
    //  return
    // }

    // 九宫格「@#」键（3.2.7）：组字中当分词键（送 RIME 分隔符 '），没在组字时直接上屏「@」，
    // 不进 t9 方案的标点菜单。豆包此键的点按行为没有参考，属估值。
    if keyboardContext.keyboardType.isChineseNineGrid, text == "@" {
      if rimeContext.userInputKey.isEmpty {
        textDocumentProxy.insertText("@")
      } else if !rimeContext.tryHandleInputText("'") {
        Logger.statistics.error("nine grid delimiter not handled")
      }
      return
    }

    // rime 引擎处理
    let handled = rimeContext.tryHandleInputText(text)
    if !handled {
      Logger.statistics.error("try handle input text: \(text), handle false")
      insertTextPatch(text)
      return
    }
  }

  open func selectNextKeyboard() {
    // advanceToNextInputMode()
  }

  open func selectNextLocale() {
//    keyboardContext.selectNextLocale()
  }

  open func setKeyboardType(_ type: KeyboardType) {
    // TODO: 键盘切换
//    if !rimeContext.userInputKey.isEmpty, type.isCustom || type.isChinesePrimaryKeyboard || type.isChineseNineGrid || type.isAlphabetic {
//      textDocumentProxy.insertText(rimeContext.userInputKey)
//      rimeContext.reset()
//    }
    keyboardContext.setKeyboardType(type)
  }

  open func setKeyboardCase(_ casing: KeyboardCase) {
    if keyboardContext.keyboardType.isChinesePrimaryKeyboard {
      keyboardContext.setKeyboardType(.chinese(casing))
      return
    }

    if case .custom(let name, _) = keyboardContext.keyboardType {
      keyboardContext.setKeyboardType(.custom(named: name, case: casing))
      return
    }

    keyboardContext.setKeyboardType(.alphabetic(casing))
  }

  open func openUrl(_ url: URL?) {
    // iOS 18 起 UIApplication 的 openURL: 已失效，先走 openURL:options:completionHandler:（同一条响应链），
    // 找不到再回落到旧的 openURL:。只用于打开本 App 自己的 URL（如豆包风格工具栏的 ⌘ 按钮），不联网。
    if let url = url {
      let modernSelector = NSSelectorFromString("openURL:options:completionHandler:")
      var modernResponder = self as UIResponder?
      while let r = modernResponder {
        if r.responds(to: modernSelector) {
          typealias OpenURLFunction = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
          let function = unsafeBitCast(r.method(for: modernSelector), to: OpenURLFunction.self)
          function(r, modernSelector, url as NSURL, NSDictionary(), nil)
          return
        }
        modernResponder = r.next
      }
    }
    let selector = sel_registerName("openURL:")
    var responder = self as UIResponder?
    while let r = responder, !r.responds(to: selector) {
      responder = r.next
    }
    _ = responder?.perform(selector, with: url)
  }

  open func resetInputEngine() {
    rimeContext.reset()
  }

  open func insertRimeKeyCode(_ keyCode: Int32) {
    // 3.2.37: 空格/回车/制表等按键也是打字，粘贴板提示让位。
    keyboardContext.pasteboardHintStore.dismissHint()
    // 豆包风格：组字中回车键显示「确定」，点按上屏拼音原文（如 wzry），不经 RIME 的回车绑定。九宫格不变。
    if keyCode == XK_Return, keyboardContext.isDoubaoStyleEnabled, keyboardContext.deviceType == .phone,
       !keyboardContext.keyboardType.isChineseNineGrid, !rimeContext.userInputKey.isEmpty {
      let raw = rimeContext.getInputKeys()
      rimeContext.reset()
      if !raw.isEmpty { textDocumentProxy.insertText(raw) }
      return
    }
    guard rimeContext.tryHandleInputCode(keyCode) else {
      tryHandleSpecificCode(keyCode)
      return
    }
  }

  open func returnLastKeyboard() {
    keyboardContext.setKeyboardType(keyboardContext.returnKeyboardType())
  }

  // MARK: - Syncing

  /**
   Perform a text context sync.

   执行文本上下文同步。

   This is performed anytime the text is changed to ensure
   that ``keyboardTextContext`` is synced with the current
   text document context content.

   在更改文本时执行此操作，以确保 ``keyboardTextContext`` 与当前文本文档上下文内容同步。
   */
  open func performTextContextSync() {
    keyboardTextContext.sync(with: self)
    // 3.2.43: 每次按键动作结束后刷新 AI 键可用状态（代理文本下一拍才更新）。
    refreshAIPolishStateSoon()
  }

  // MARK: - Autocomplete

  /**
   The text that is provided to the ``autocompleteProvider``
   when ``performAutocomplete()`` is called.

   调用 ``performAutocomplete()`` 时提供给 ``autocompleteProvider`` 的文本。

   By default, the text document proxy's current word will
   be used. You can override this property to change that.

   默认情况下，将使用文本文档代理的当前单词。
   您可以覆盖此属性来更改。
   */
  open var autocompleteText: String? {
    textDocumentProxy.currentWord
  }

  /**
   Insert an autocomplete suggestion into the document.

   在文档中插入自动完成建议。

   By default, this call the `insertAutocompleteSuggestion`
   in the text document proxy, and then triggers a release
   in the keyboard action handler.

   默认情况下，这会调用文本文档代理中的 `insertAutocompleteSuggestion`，
   然后在键盘操作 handler 中触发 .release 操作。
   */
  open func insertAutocompleteSuggestion(_ suggestion: AutocompleteSuggestion) {
    textDocumentProxy.insertAutocompleteSuggestion(suggestion)
    keyboardActionHandler.handle(.release, on: .character(""))
  }

  /**
   Whether or not autocomplete is enabled.

   是否启用自动完成功能。

   By default, autocomplete is enabled as long as
   ``AutocompleteContext/isEnabled`` is `true`.

   默认情况下，只要 ``AutocompleteContext/isEnabled`` 为 `true`，自动完成功能就会启用。
   */
  open var isAutocompleteEnabled: Bool {
    autocompleteContext.isEnabled
  }

  /**
   Perform an autocomplete operation.

   执行自动完成操作。

   You can override this function to extend or replace the
   default logic. By default, it uses the `currentWord` of
   the ``textDocumentProxy`` to perform autocomplete using
   the current ``autocompleteProvider``.

   您可以重载此函数来扩展或替换默认逻辑。
   默认情况下，它会使用 ``textDocumentProxy`` 的 `currentWord`
   来使用当前的 ``autocompleteProvider`` 执行自动完成。
   */
  open func performAutocomplete() {
    guard isAutocompleteEnabled else { return }
    guard let text = autocompleteText else { return resetAutocomplete() }
    autocompleteProvider.autocompleteSuggestions(for: text) { [weak self] result in
      self?.updateAutocompleteContext(with: result)
    }
  }

  /**
   Reset the current autocomplete state.

   重置当前的自动完成状态。

   You can override this function to extend or replace the
   default logic. By default, it resets the suggestions in
   the ``autocompleteContext``.

   您可以重载此函数来扩展或替换默认逻辑。
   默认情况下，它会重置 ``autocompleteContext`` 中的 suggestion。
   */
  open func resetAutocomplete() {
    autocompleteContext.reset()
  }

  // MARK: - Dictation 听写

  /**
   The configuration to use when performing dictation from
   the keyboard extension.

   使用键盘扩展功能进行听写时要使用的配置。

   By default, this uses the `appGroupId` and `appDeepLink`
   properties from ``dictationContext``, so make sure that
   you call ``DictationContext/setup(with:)`` before using
   the dictation features in your keyboard extension.

   默认情况下，它会使用 ``dictationContext`` 中的 `appGroupId` 和 `appDeepLink` 属性，
   因此请确保在键盘扩展中使用听写功能前调用 ``DictationContext/setup(with:)` 。
   */
//  public var dictationConfig: KeyboardDictationConfiguration {
//    .init(
//      appGroupId: dictationContext.appGroupId ?? "",
//      appDeepLink: dictationContext.appDeepLink ?? ""
//    )
//  }

  /**
   Perform a keyboard-initiated dictation operation.

   执行键盘启动的听写操作。

   > Important: ``DictationContext/appDeepLink`` must have
   been set before this is called. The link must open your
   app and start dictation. See the docs for more info.

   > 重要：必须在调用此链接之前设置``DictationContext/appDeepLink``。
   > 链接必须打开主应用程序并开始听写。更多信息请参阅文档。
   */
//  public func performDictation() {
//    Task {
//      do {
//        try await dictationService.startDictationFromKeyboard(with: dictationConfig)
//      } catch {
//        await MainActor.run {
//          dictationContext.lastError = error
//        }
//      }
//    }
//  }
}

// MARK: - Private Functions

private extension KeyboardInputViewController {
  /// 刷新属性
  func refreshProperties() {
    refreshLayoutProvider()
    refreshCalloutActionContext()
  }

  /// 刷新呼出操作上下文
  func refreshCalloutActionContext() {
    calloutContext.action = ActionCalloutContext(
      actionHandler: keyboardActionHandler,
      actionProvider: calloutActionProvider
    )
  }

  /// 刷新布局 Provider
  func refreshLayoutProvider() {
    keyboardLayoutProvider.register(
      inputSetProvider: inputSetProvider
    )
  }

  /**
   Set up an initial width to avoid broken SwiftUI layouts.

   设置键盘初始宽度，以避免 SwiftUI 布局被破坏。
   */
  func setupInitialWidth() {
    view.frame.size.width = UIScreen.main.bounds.width
    Logger.statistics.debug("view frame width: \(UIScreen.main.bounds.width)")
  }

  /**
   Setup locale observation to handle locale-based changes.

   设置本地化观测，以处理基于本地化的更改。
   */
  func setupLocaleObservation() {
//    keyboardContext.$locale.sink { [weak self] in
//      guard let self = self else { return }
//      let locale = $0
//      self.primaryLanguage = locale.identifier
//      self.autocompleteProvider.locale = locale
//    }.store(in: &cancellables)
  }

  /**
   Set up the standard next keyboard button behavior.

   设置标准的下一个键盘按钮行为。
   */
  func setupNextKeyboardBehavior() {
    NextKeyboardController.shared = self
  }

  var needNumberKeyboard: Bool {
    switch textDocumentProxy.keyboardType {
    case .numbersAndPunctuation, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad: return true
    default: return false
    }
  }

  /**
   RIME 引擎设置
   */
  func setupRIME() {
    // 异步 RIME 引擎启动
    Task.detached { [unowned self] in
      // 完全访问记录：每次弹出都读 hasFullAccess、连时间一起写进组。
      // 注意：无完全访问时键盘写不进组容器，false 记录写不落地；
      // 关掉完全访问后记录停留在最后一次开着的状态（已知限制）。
      UserDefaults.hamster.fullAccessRecord = (value: await self.hasFullAccess, date: Date())
      // 弹出计时起点（viewWillAppear 里已记好）。
      let popupStart = await self.popupStartTime

      // 每次键盘出现都先检查组里部署产物：主 App 重新部署后 build、
      // installation.yaml 或 default.custom.yaml 的时间戳会变，
      // 签名对不上就重新同步；同步过就重启引擎，让新 build 生效。
      // 以前只在引擎没跑时同步一次：键盘进程已在跑时，
      // 主 App 里换方案或重部署永远收不到，键盘一直用旧 build、旧方案。
      var buildChanged = false
      do {
        buildChanged = try FileManager.syncAppGroupRimeBuildToSandbox()
      } catch {
        Logger.statistics.error("sync app group rime build error: \(error.localizedDescription)")
      }

      // 每次出现都从组 plist 重读偏好，不依赖 VC 是否重建。
      let configuration = await self.reloadKeyboardConfiguration()

      // 弹出耗时调试开关（默认关）：只在开时才在键盘内显示本次弹出耗时。
      let showPopupLatency = configuration?.keyboard?.showPopupLatency ?? false

      // 清空个人词库（3.2.5）：主 App 点「清空」会写新令牌；与键盘本地记录不同 →
      // 先停引擎（让 LevelDB 释放），删键盘沙盒里的 *.userdb / *.userdb.txt（含 sync/），记下令牌，后面照常启动。
      if let token = configuration?.rime?.userDictionaryResetToken, !token.isEmpty,
         UserDefaults.standard.string(forKey: hamsterUserDictionaryResetTokenKey) != token
      {
        if await rimeContext.isRunning {
          await self.shutdownRIME()
        }
        FileManager.removeRimeUserDictionaries(in: FileManager.sandboxUserDataDirectory)
        UserDefaults.standard.set(token, forKey: hamsterUserDictionaryResetTokenKey)
        buildChanged = true
      }

      if await rimeContext.isRunning {
        if buildChanged {
          // 重启引擎，让新 build 生效；start 里会重新选方案。
          await shutdownRIME()
        } else {
          // 引擎在跑、build 没变：只重新应用当前方案，
          // 主 App 里切过方案后不用重启键盘也生效。
          let _ = rimeContext.setupRimeInputSchema()
          await MainActor.run {
            self.keyboardContext.refreshInitialKeyboardTypeFromConfiguration()
            self.syncRimeSchemaWithKeyboardType()
          }
          await self.applyKeyboardPreferences(configuration)
          await self.reportPopupLatency(startTime: popupStart, enabled: showPopupLatency)
          return
        }
      }

      // 只创建私有目录，不覆盖已有学习数据。方案/用户词同步和重置需要单独的版本化协议。
      do {
        try FileManager.default.createDirectory(
          at: FileManager.sandboxUserDataDirectory,
          withIntermediateDirectories: true,
          attributes: nil
        )
      } catch {
        Logger.statistics.error("create keyboard RIME user data directory error: \(error.localizedDescription)")
        await self.reportPopupLatency(startTime: popupStart, enabled: showPopupLatency)
        return
      }

      if let maximumNumberOfCandidateWords = configuration?.rime?.maximumNumberOfCandidateWords {
        await rimeContext.setMaximumNumberOfCandidateWords(maximumNumberOfCandidateWords)
      }

      if let swipePaging = configuration?.toolbar?.swipePaging {
        await rimeContext.setUseContextPaging(swipePaging == false)
      }

      // 该参数在现有实现中选择 UserData 路径，并非此处报告系统权限。
      // 即使其他复用此控制器的扩展拥有完全访问，也始终使用扩展私有目录。
      await rimeContext.start(hasFullAccess: false)

      // v3：无 App Group 时 build/hamster.plist 是在 start() 的键盘本地
      // 准备里刚写好的，context 初始化时还读不到、初始类型落到了默认
      // 26 键；这里重读配置并改判一次，首次弹出也能直接落在配置的
      // 初始键盘（九宫格）上，用户手动切过键盘时改判自动让路。
      let _ = await self.reloadKeyboardConfiguration()
      await MainActor.run { self.keyboardContext.refreshInitialKeyboardTypeFromConfiguration() }

      let simplifiedModeKey = configuration?.rime?.keyValueOfSwitchSimplifiedAndTraditional ?? ""
      await rimeContext.syncTraditionalSimplifiedChineseMode(simplifiedModeKey: simplifiedModeKey)

      await MainActor.run { self.syncRimeSchemaWithKeyboardType() }
      await self.applyKeyboardPreferences(configuration)
      await self.reportPopupLatency(startTime: popupStart, enabled: showPopupLatency)
    }
  }

  /// 从组里 build/hamster.plist 重读配置并更新 keyboardContext，
  /// 返回重读后的配置（读失败时返回旧配置）。
  private func reloadKeyboardConfiguration() -> HamsterConfiguration? {
    keyboardContext.reloadHamsterConfiguration()
    return keyboardContext.hamsterConfiguration
  }

  /// 上报本次弹出耗时（调试开关开时才显示）。
  /// 起点：viewWillAppear（键盘即将弹出）；终点：setupRIME 任务结束
  ///（引擎已启动、方案已应用、偏好已应用，可接受输入）。
  private func reportPopupLatency(startTime: CFAbsoluteTime, enabled: Bool) async {
    guard enabled else { return }
    let milliseconds = max(0, Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000))
    await MainActor.run { self.showPopupLatencyToast(milliseconds: milliseconds) }
  }

  /// 在键盘内短暂显示弹出耗时（调试用，3 秒后自动消失；开关关时不创建）。
  @MainActor
  private func showPopupLatencyToast(milliseconds: Int) {
    latencyToastLabel?.removeFromSuperview()
    let label = UILabel()
    label.text = "  弹出耗时 \(milliseconds) ms  "
    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.textColor = .secondaryLabel
    label.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.9)
    label.layer.cornerRadius = 8
    label.clipsToBounds = true
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(label)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      label.heightAnchor.constraint(equalToConstant: 28),
    ])
    latencyToastLabel = label
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak label] in
      label?.removeFromSuperview()
      if self?.latencyToastLabel === label {
        self?.latencyToastLabel = nil
      }
    }
  }

}

// MARK: - 方案同步（internal：单测直接覆盖 3.2.41 播种时序，封装仍限模块内）

extension KeyboardInputViewController {
  /// 九宫格 → t9；中文 26 键 / 自定义键盘 → 用户方案；数字、符号、英文等层不动方案。
  @MainActor
  func syncRimeSchemaWithKeyboardType() {
    let type = keyboardContext.keyboardType
    var changed = false
    if type.isChineseNineGrid {
      changed = rimeContext.syncT9Schema(nineGrid: true)
      // 3.2.41: 方案切好后立即按光标前文补播种一次（此前弹出瞬间播种常因
      // Rime 异步启动、t9 方案未就绪被挡掉，中文只能等 0.4 秒定时补播）。
      // 豆包分支不碰；幂等与组字保护在 seedPredictionsFromDocumentContext 内。
      if !keyboardContext.isDoubaoStyleEnabled, rimeContext.t9SchemaActive {
        rimeContext.seedPredictionsFromDocumentContext(textDocumentProxy.documentContextBeforeInput)
      }
    } else if type.isChinesePrimaryKeyboard || type.isCustom {
      changed = rimeContext.syncT9Schema(nineGrid: false)
    }
    // 换方案后 RIME 运行时开关按新方案默认值重置：重新应用 emoji 候选开关。
    if changed {
      rimeContext.setEmojiCandidateEnabled(keyboardContext.hamsterConfiguration?.rime?.emojiCandidateEnabled ?? true)
    }
    // 3.2.18: 英文联想只在字母布局活动：切入时预热词索引（懒加载，
    // 扩展启动不预载），切走时清空、完全让位给中文候选流。
    if type.isAlphabetic {
      keyboardContext.englishSuggestionStore.warmUp()
      // 3.2.39: 切布局/弹出时的现有前文只作基线，不触发学习。
      keyboardContext.englishSuggestionStore.primeLearningContext(textDocumentProxy.documentContextBeforeInput)
      // 3.2.35: 切入字母布局时按当前光标前文立即刷新（句首/空格后出预测）。
      refreshEnglishSuggestions()
    } else {
      keyboardContext.englishSuggestionStore.clear()
    }
  }
}

private extension KeyboardInputViewController {
  func shutdownRIME() {
    /// 停止引擎，触发自造词等数据落盘
    rimeContext.shutdown()
  }

  /// Combine 观测 RIME 引擎中的用户输入及上屏文字
  func setupCombineRIMEInput() {
    rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] inputText in
        guard let self = self else { return }
        // 3.2.37: 中文开始组字（userInputKey 非空）时粘贴板提示让位。
        if !inputText.isEmpty {
          self.keyboardContext.pasteboardHintStore.dismissHint()
        }

        // 获取与清空在一起，防止重复上屏
        var commitText = self.rimeContext.commitText
        self.rimeContext.resetCommitText()

        // 写入上屏文字
        if !commitText.isEmpty {
          // 九宫格编码转换
          if keyboardContext.keyboardType.isChineseNineGrid {
            commitText = commitText.replaceT9pinyin
          }

          self.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))

          // 写入 userInputKey
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) {
            self.insertTextPatch(commitText)
          }
        }

        // 非嵌入模式在 CandidateWordsView.swift 中处理，直接输入 Label 中
        guard self.keyboardContext.enableEmbeddedInputMode else { return }

        // 写入 userInputKey
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) {
          if self.keyboardContext.keyboardType.isChineseNineGrid {
            let t9UserInputKey = self.rimeContext.t9UserInputKey
            self.textDocumentProxy.setMarkedText(t9UserInputKey, selectedRange: NSMakeRange(t9UserInputKey.utf8.count, 0))
            return
          }
          self.textDocumentProxy.setMarkedText(inputText, selectedRange: NSMakeRange(inputText.utf8.count, 0))
        }
      }
      .store(in: &cancellables)

//    rimeContext.registryHandleUserInputKeyChanged { [weak self] inputText in
//      guard let self = self else { return }
//
//      // 获取与清空在一起，防止重复上屏
//      let commitText = self.rimeContext.commitText
//      self.rimeContext.resetCommitText()
//
//      // 写入上屏文字
//      if !commitText.isEmpty {
//        self.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
//
//        // 写入 userInputKey
//        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) {
//          self.insertTextPatch(commitText)
//        }
//      }
//
//      // 非嵌入模式在 CandidateWordsView.swift 中处理，直接输入 Label 中
//      guard self.keyboardContext.enableEmbeddedInputMode else { return }
//
//      // 写入 userInputKey
//      DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) {
//        if self.keyboardContext.keyboardType.isChineseNineGrid {
//          let t9UserInputKey = self.rimeContext.t9UserInputKey
//          self.textDocumentProxy.setMarkedText(t9UserInputKey, selectedRange: NSMakeRange(t9UserInputKey.utf8.count, 0))
//          return
//        }
//        self.textDocumentProxy.setMarkedText(inputText, selectedRange: NSMakeRange(inputText.utf8.count, 0))
//      }
//    }
  }

  /// 在 ``textDocumentProxy`` 的文本发生变化后，尝试更改为首选键盘类型
  func tryChangeToPreferredKeyboardTypeAfterTextDidChange() {
    let context = keyboardContext
    let shouldSwitch = keyboardBehavior.shouldSwitchToPreferredKeyboardTypeAfterTextDidChange()
    guard shouldSwitch else { return }
    setKeyboardType(context.preferredKeyboardType)
  }

  /**
   Update the autocomplete context with a certain result.

   根据特定结果更新自动完成的上下文。

   This is performed async to avoid that any network-based
   operations update the context from a background thread.

   这是同步执行的，需要避免任何基于网络的操作从后台线程更新上下文。
   */
  func updateAutocompleteContext(with result: AutocompleteResult) {
    DispatchQueue.main.async { [weak self] in
      guard let context = self?.autocompleteContext else { return }
      switch result {
      case .failure(let error): context.lastError = error
      case .success(let result): context.suggestions = result
      }
    }
  }

  /// 3.2.39: 字母布局直打完整词后按空格/换行上屏前记词与相邻词对。
  private func learnEnglishWordIfWhitespace(_ text: String) {
    guard keyboardContext.keyboardType.isAlphabetic, !text.isEmpty else { return }
    guard text.allSatisfy({ $0.isWhitespace }) else { return }
    keyboardContext.englishSuggestionStore.learnCommittedWord(
      inContextBeforeInput: textDocumentProxy.documentContextBeforeInput)
  }

  /// 上屏补丁：增加了成对符号/光标回退/返回主键盘的支持
  func insertTextPatch(_ insertText: String) {
    learnEnglishWordIfWhitespace(insertText)
    // 替换为成对符号
    let text = keyboardContext.getPairSymbols(insertText)

    // 检测光标是否需要回退
    if keyboardContext.cursorBackOfSymbols(key: text) {
      // 检测是否有选中的文字，可以居中的光标将自动包裹选中的文本
      if text.count > 0, text.count % 2 == 0 {
        let selectText = textDocumentProxy.selectedText ?? ""
        let halfLength = text.count / 2
        let firstHalf = String(text.prefix(halfLength))
        let secondHalf = String(text.suffix(halfLength))
        textDocumentProxy.insertText("\(firstHalf)\(selectText)\(secondHalf)")
        // 如果选中的文字为空，将光标挪到中间，否则不用移动
        let offset = selectText.count == 0 ? halfLength : 0
        self.adjustTextPosition(byCharacterOffset: -offset)
      } else {
        textDocumentProxy.insertText(text)
        self.adjustTextPosition(byCharacterOffset: -1)
      }
    } else {
      textDocumentProxy.insertText(autoSpacePrefix(for: text) + text)
    }
    scheduleEnglishSuggestionsRefresh()
    refreshDoubaoReturnKeySoon()

    // 检测是否需要返回主键盘
    let returnToPrimaryKeyboard = keyboardContext.returnToPrimaryKeyboardOfSymbols(key: insertText)
    if returnToPrimaryKeyboard {
      keyboardContext.setKeyboardType(keyboardContext.returnKeyboardType())
    }
  }
}

/// 键盘本地记录的「清空个人词库」令牌（键盘自己的 UserDefaults，3.2.5）
private let hamsterUserDictionaryResetTokenKey = "hamster.userDictionaryResetToken.applied"

extension UIKeyboardType {
  var isNumberType: Bool {
    switch self {
    // 数字键盘
    case .numberPad, .numbersAndPunctuation, .phonePad, .decimalPad, .asciiCapableNumberPad: return true
    default: return false
    }
  }
}
