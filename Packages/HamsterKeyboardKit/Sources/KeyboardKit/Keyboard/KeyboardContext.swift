//
//  KeyboardContext.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2020-06-15.
//  Copyright © 2020-2023 Daniel Saidi. All rights reserved.
//

import Combine
import Foundation
import HamsterKit
import OSLog
import UIKit
// import ZippyJSON

/**
 This class provides keyboard extensions with contextual and
 observable information about the keyboard extension itself.

 该类为键盘扩展提供有关键盘扩展本身的上下文和可观测信息。

 You can use ``locale`` to get and set the raw locale of the
 keyboard or use the various `setLocale(...)` functions that
 support using both `Locale` and ``KeyboardLocale``. You can
 use ``locales`` to set all the available locales, then call
 ``selectNextLocale()`` to select the next available locale.

 您可以使用 ``locale`` 获取和设置键盘的本地化信息， 或者使用各种同时支持使用 `Locale` 和 `KeyboardLocale` 的 `setLocale(...)` 函数。
 可以使用 ``locales`` 设置所有可用的本地化语言，然后调用 ``selectNextLocale()`` 选择下一个可用的本地化语言。

 KeyboardKit automatically creates an instance of this class
 and binds the created instance to the keyboard controller's
 ``KeyboardInputViewController/keyboardContext``.

 KeyboardKit 会自动创建该类的实例，并将创建的实例绑定到 Keyboard Controller 的 ``KeyboardInputViewController/keyboardContext`` 中。
 */
public class KeyboardContext: ObservableObject {
  /**
   The property can be set to override auto-capitalization
   information provided by ``autocapitalizationType``.

   设置该属性可覆盖 ``autocapitalizationType`` 提供的自动大写信息。
   */
  @Published
  public var autocapitalizationTypeOverride: KeyboardAutocapitalizationType?

  /**
   The device type that is currently used.

   当前使用的设备类型。

   By default, this is ``DeviceType/current``, but you can
   change it to anything you like.

   默认情况下，这是 ``DeviceType/current``'，但您可以随意更改。
   */
  @Published
  public var deviceType: DeviceType = .current

  /**
   Whether or not the input controller has a dictation key.

   是否有听写按键。
   */
  @Published
  public var hasDictationKey: Bool = false

  /**
   Whether or not the extension has been given full access.

   扩展程序是否已被授予完全访问权限。
   */
  @Published
  public var hasFullAccess: Bool = false

  /**
   The current interface orientation.

   当前界面的方向。
   */
  @Published
  public var interfaceOrientation: InterfaceOrientation = .portrait

  /**
   Whether or not auto-capitalization is enabled.

   是否启用自动大写。

   You can set this to `false` to override the behavior of
   the text document proxy.

   您可以将其设置为 "false"，以覆盖 text document proxy 的行为。
   */
  @Published
  public var isAutoCapitalizationEnabled = true

  /**
   Whether or not the keyboard is in floating mode.

   键盘是否处于浮动模式。
   */
  @Published
  public var isKeyboardFloating = false

  /**
   An optional dictation replacement action, which will be
   used by some ``KeyboardLayoutProvider`` implementations.

   可选的听写替换操作，某些 ``KeyboardLayoutProvider`` 实现将使用该操作。

   > Warning: This will be deprecated and not used anymore
   in KeyboardKit 7.9.9, then eventually removed in 8.0. A
   replacement is to use a custom ``KeyboardLayoutProvider``
   instead, which allows greater configuration options.

   > 警告：在 KeyboardKit 7.9.9 中将被废弃并不再使用，最终将在 8.0 中移除。
   > 取而代之的是使用自定义的 ``KeyboardLayoutProvider`` ，它允许更多的配置选项。
   */
  @Published
  public var keyboardDictationReplacement: KeyboardAction?

  /**
   The keyboard type that is currently used.

   当前使用的键盘类型。默认中文九宫格
   */
  public private(set) lazy var keyboardType = KeyboardType.chineseNineGrid

  /// 初始键盘类型是否只是「配置没读到时的硬编码默认（中文九宫格）」。
  /// 无 App Group 时 build/hamster.plist 由键盘本地准备在引擎启动阶段
  /// 才写好（见 RimeContext.prepareKeyboardLocalDataIfNeeded），context
  /// 初始化时读不到配置、初始类型只能先落默认九宫格；配置就绪后由
  /// refreshInitialKeyboardTypeFromConfiguration() 改判回配置值。
  /// 用户手动切过键盘（setKeyboardType 被调用）即清掉，不再改判。
  private var keyboardTypeIsUnconfiguredDefault = false

  /// 主键盘类型栈：用来做返回主键盘的栈结构
  private lazy var primaryKeyboardStack = [KeyboardType]()

  private lazy var keyboardTypeSubject = PassthroughSubject<KeyboardType, Never>()
  public var keyboardTypePublished: AnyPublisher<KeyboardType, Never> {
    keyboardTypeSubject.eraseToAnyPublisher()
  }

  /**
   The locale that is currently being used.

   当前使用的本地语言。

   This uses `Locale` instead of ``KeyboardLocale``, since
   keyboards can use locales that are not in that enum.

   这将使用 `Locale` 而不是 `KeyboardLocale``，因为键盘可以使用不在该枚举中的本地语言。
   */
//  @Published
//  public var locale = Locale.current

  /**
   The locales that are currently enabled for the keyboard.

   键盘当前启用的本地语言列表。
   */
//  @Published
//  public var locales: [Locale] = [.current]

  /**
   An custom locale to use when displaying other locales.

   自定义本地语言，用于显示其他本地语言。

   If no locale is specified, the ``locale`` will be used.

   如果未指定 locale，则将使用 ``locale``。
   */
//  @Published
//  public var localePresentationLocale: Locale?

  /**
   Whether or not the keyboard should (must) have a switch
   key for selecting the next keyboard.

   键盘是否应该（必须）有用于选择下一个键盘的切换键。
   */
  @Published
  public var needsInputModeSwitchKey = false

  /**
   Whether or not the context prefers autocomplete.

   上下文是否偏好自动完成。

   The property is set every time the proxy syncs with the
   controller. You can ignore it if you want.

   proxy 每次与 controller 同步时都会设置该属性。如果需要，可以忽略它。
   */
  @Published
  public var prefersAutocomplete = true

  /**
   The primary language that is currently being used.

   目前使用的主要语言。
   */
  @Published
  public var primaryLanguage: String?

  /**
   The screen size, which is used by some library features.

   屏幕尺寸，用于某些 Library 功能。
   */
  @Published
  public var screenSize = CGSize.zero

  /**
   The space long press behavior to use.

   空格长按的行为。
   */
  @Published
  public var spaceLongPressBehavior = SpaceLongPressBehavior.moveInputCursor

  /**
   The main text document proxy.
   */
  @Published
  public var mainTextDocumentProxy: UITextDocumentProxy = PreviewTextDocumentProxy()

  /**
   The text document proxy that is currently active.

   当前激活的 text document proxy。
   */
  @Published
  public var textDocumentProxy: UITextDocumentProxy = PreviewTextDocumentProxy()

  /**
   The text input mode of the input controller.

   controler 的文本输入模式。
   */
  @Published
  public var textInputMode: UITextInputMode?

  /**
   The input controller's current trait collection.

   controller 的当前特质集合。
   */
  @Published
  public var traitCollection = UITraitCollection()

  /// 候选区域状态
  @Published
  public var candidatesViewState: CandidateBarView.State = .collapse

  /// 3.2.18: 英文（字母）布局的前端联想状态。仅字母布局使用；
  /// 中文布局下候选栏只读 rimeContext，本 store 恒为空、完全让位。
  public let englishSuggestionStore = EnglishSuggestionStore()

  /// 3.2.37: 粘贴板提示状态（预测栏前四字符、点选上屏）。
  public let pasteboardHintStore = PasteboardHintStore()

  /// 3.2.43: 九键 AI 润色状态（状态机 + 请求 + 可用性）。
  public let aiPolishStore: AIPolishStore

  /**
   Hamster 应用配置
   */
  public var hamsterConfiguration: HamsterConfiguration?

  /**
   Create a context instance.

   创建 context 实例
   */
  public init(aiPolishStore: AIPolishStore = AIPolishStore()) {
    self.aiPolishStore = aiPolishStore
  }

  /**
   Create a context instance that is initially synced with
   the provided `controller` and that sets `screenSize` to
   the main screen size.

   创建一个 context 实例，初始时与提供的 `controller` 同步，并将 `screenSize` 设置为主屏幕尺寸。

   - Parameters:
   - controller: The controller with which the context should sync, if any.
   Context 应与之同步的 controller（如果有）。
   */
  public convenience init(
    controller: KeyboardInputViewController?
  ) {
    self.init()

    guard let controller = controller else { return }

    reloadHamsterConfiguration()

    // 初始键盘类型
    self.keyboardType = selectKeyboard
    // 配置里没给初始类型（多半是 hamster.plist 还没生成、根本没读到配置）时，
    // 上面的类型只是硬编码默认；记下来，等配置就绪后改判一次。
    self.keyboardTypeIsUnconfiguredDefault = (hamsterConfiguration?.keyboard?.useKeyboardType == nil)
    // 3.2.39: 有上次缩回时的布局记录就恢复它（豆包分支保持原样）。
    restoreLastKeyboardTypeIfNeeded()

    self.handleInputModeBuilder = { [unowned controller] from, with in
      controller.handleInputModeList(from: from, with: with)
    }

    sync(with: controller)
  }

  var handleInputModeBuilder: ((_ from: UIView, _ with: UIEvent) -> Void)?
  @objc func handleInputModeListFromView(from: UIView, with: UIEvent) {
    handleInputModeBuilder?(from, with)
  }

  // MARK: - Hamster Configuration

  /// 上次成功重读的配置文件修改时间；没变就跳过重读，省掉约 28ms。
  /// 写盘是 removeItem + createFile（每次建新文件），mtime 一定会更新，开关改动不会漏读。
  private var hamsterConfigurationFileModificationDate: Date?

  /// 从组里 build/hamster.plist 重读配置（每次键盘出现时调，不要只依赖 init 时读的那一份）。
  /// 文件没变时直接跳过；读失败时保留上一次的配置，不清空。
  func reloadHamsterConfiguration() {
    let plistURL = FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist")
    // mtime 没变就跳过；文件不存在或首次运行（缓存为空）时正常重读。
    if let mtime = try? FileManager.default.attributesOfItem(atPath: plistURL.path)[.modificationDate] as? Date,
       mtime == hamsterConfigurationFileModificationDate {
      return
    }
    do {
      // plist 格式大约 28.48 ms/ 27.59 ms（yaml 约 122 ms，json 约 40 ms）
      let data = try Data(contentsOf: plistURL)
      self.hamsterConfiguration = try PropertyListDecoder().decode(HamsterConfiguration.self, from: data)
      hamsterConfigurationFileModificationDate = try? FileManager.default.attributesOfItem(atPath: plistURL.path)[.modificationDate] as? Date
    } catch {
      Logger.statistics.error("load build/hamster.yaml error: \(error.localizedDescription)")
    }
  }

  /// 用户设置的键盘类型
  lazy var selectKeyboard: KeyboardType = {
    // 首次安装默认中文九宫格（3.2.39：与上次布局记忆配套）。
    let defaultKeyboard: KeyboardType = .chineseNineGrid
    let base = hamsterConfiguration?.keyboard?.useKeyboardType
    // 豆包风格工具箱「键盘选择」在键盘里改的（存键盘自己沙盒；主 App 之后改了就以主 App 为准）。
    if isDoubaoStyleEnabled, let local = DoubaoLocalSettings.keyboardType(base: base), let type = local.keyboardType {
      return type
    }
    return base?.keyboardType ?? defaultKeyboard
  }()

  /// 是否启用分号键
  lazy var displaySemicolonButton: Bool = hamsterConfiguration?.keyboard?.displaySemicolonButton ?? false

  /// 是否启用分类符号按键
  var displayClassifySymbolButton: Bool {
    hamsterConfiguration?.keyboard?.displayClassifySymbolButton ?? true
  }

  /// 是否启用中英切换键
  var displayChineseEnglishSwitchButton: Bool {
    hamsterConfiguration?.keyboard?.displayChineseEnglishSwitchButton ?? true
  }

  /// 空格左侧自定义按键
  var displaySpaceLeftButton: Bool {
    hamsterConfiguration?.keyboard?.displaySpaceLeftButton ?? false
  }

  var spaceLeftButtonProcessByRIME: Bool {
    hamsterConfiguration?.keyboard?.spaceLeftButtonProcessByRIME ?? true
  }

  /// 空格左侧按键键值
  var keyValueOfSpaceLeftButton: String {
    hamsterConfiguration?.keyboard?.keyValueOfSpaceLeftButton ?? ""
  }

  /// 空格右侧自定义按键
  var displaySpaceRightButton: Bool {
    hamsterConfiguration?.keyboard?.displaySpaceRightButton ?? false
  }

  var spaceRightButtonProcessByRIME: Bool {
    hamsterConfiguration?.keyboard?.spaceRightButtonProcessByRIME ?? true
  }

  /// 空格右侧按键键值
  var keyValueOfSpaceRightButton: String {
    hamsterConfiguration?.keyboard?.keyValueOfSpaceRightButton ?? ""
  }

  /// 中英切换键是否位于空格左侧
  var chineseEnglishSwitchButtonIsOnLeftOfSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.chineseEnglishSwitchButtonIsOnLeftOfSpaceButton ?? true
  }

  /// 是否开启工具栏
  var enableToolbar: Bool {
    hamsterConfiguration?.toolbar?.enableToolbar ?? true
  }

  /// 是否开启按键气泡
  var displayButtonBubbles: Bool {
    (hamsterConfiguration?.keyboard?.displayButtonBubbles ?? false) && keyboardType.displayButtonBubbles
  }

  /// 工具栏应用图标按钮
  var displayAppIconButton: Bool {
    hamsterConfiguration?.toolbar?.displayAppIconButton ?? false
  }

  /// 工具栏键盘 dismiss 按键
  var displayKeyboardDismissButton: Bool {
    hamsterConfiguration?.toolbar?.displayKeyboardDismissButton ?? false
  }

  /// 数字九宫格符号列表
  var symbolsOfNumericNineGridKeyboard: [String] {
    hamsterConfiguration?.keyboard?.symbolsOfGridOfNumericKeyboard ?? []
  }

  /// 中文九宫格符号
  var symbolsOfChineseNineGridKeyboard: [String] {
    hamsterConfiguration?.keyboard?.symbolsOfChineseNineGridKeyboard ?? []
  }

  /// 工具栏高度
  var heightOfToolbar: CGFloat {
    // 豆包风格：工具栏（田字按钮 / 点击说话 / ∨）与候选栏同高。
    // r3 iPhone 16 Pro Max 真机：键盘顶到第一排键顶 68.3pt，减去按键上内边距 7.75 即工具栏高 60.5pt（按屏宽等比）；
    // 横屏无参考图，收窄到 44pt（估值）。
    if isDoubaoStyleEnabled, deviceType == .phone, !isKeyboardFloating {
      if interfaceOrientation.isLandscape { return 44 }
      return DoubaoMetrics.toolbarHeight(width: doubaoPortraitWidth)
    }
    let height = CGFloat(hamsterConfiguration?.toolbar?.heightOfToolbar ?? 55)
    // 液态玻璃（iOS 26 样式）：按真机截图，系统候选区比我们高约 7pt。
    // 竖屏改为 +17（40→57）：加高的 10pt 落在拼音与候选之间的留空（见 CandidateBarView.liquidGlassDividerGap），
    // 候选 cell 高度不变，观感向系统九键靠拢；横屏保持 +7 不变。
    if isLiquidGlassEnabled, interfaceOrientation.isPortrait {
      return height + 17
    }
    return isLiquidGlassEnabled ? height + 7 : height
  }

  /// 液态玻璃（iOS 26 样式）是否开启：开关开且系统 iOS 26+（配置每次弹出前重读）。
  /// 豆包风格开着时液态玻璃不生效（两者互斥，豆包优先）。
  var isLiquidGlassEnabled: Bool {
    guard #available(iOS 26.0, *) else { return false }
    if isDoubaoStyleEnabled { return false }
    return hamsterConfiguration?.keyboard?.liquidGlassStyle ?? false
  }

  /// 豆包风格外观是否开启（默认开；配置每次弹出前重读）。自定义配色方案开着时让位给配色方案。
  var isDoubaoStyleEnabled: Bool {
    if hamsterConfiguration?.keyboard?.enableColorSchema ?? false { return false }
    return hamsterConfiguration?.keyboard?.doubaoStyle ?? true
  }

  /// 豆包风格按竖屏宽度等比换算几何用的屏宽（取屏幕短边；还没拿到屏幕尺寸时按 iPhone 16 Pro Max 的 440pt）。
  var doubaoPortraitWidth: CGFloat {
    let w = min(screenSize.width, screenSize.height)
    return w > 100 ? w : 440
  }

  /// 键盘高度比例：0.8–1.3，默认 1.0。乘到每行行高上（横竖屏都生效）。
  var keyboardHeightScale: CGFloat {
    let base = hamsterConfiguration?.keyboard?.keyboardHeightScale ?? 1.0
    // 豆包风格工具箱「键盘调节」在键盘里拖的滑杆（存键盘自己沙盒，不需要完全访问；主 App 之后改了就以主 App 为准）。
    let value = isDoubaoStyleEnabled ? DoubaoLocalSettings.heightScale(base: base) : base
    guard value.isFinite else { return 1 }
    return CGFloat(min(max(value, 0.8), 1.3))
  }

  /// 工具栏编码区高度
  var heightOfCodingArea: CGFloat {
    CGFloat(hamsterConfiguration?.toolbar?.heightOfCodingArea ?? 15)
  }

  var numberKeyProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    hamsterConfiguration?.keyboard?.numberKeyProcessByRimeOnNineGridOfNumericKeyboard ?? false
  }

  var leftSymbolProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    hamsterConfiguration?.keyboard?.leftSymbolProcessByRimeOnNineGridOfNumericKeyboard ?? false
  }

  var rightSymbolProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    hamsterConfiguration?.keyboard?.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard ?? false
  }

  /// 分类符号键盘状态
  var classifySymbolKeyboardLockState: Bool {
    get {
      UserDefaults.standard.bool(forKey: "com.ihsiao.apps.hamster.keyboard.classifySymbolKeyboard.lockState")
    }
    set {
      UserDefaults.standard.set(newValue, forKey: "com.ihsiao.apps.hamster.keyboard.classifySymbolKeyboard.lockState")
    }
  }

  /// 内置键盘划动配置
  var keyboardSwipe: [KeyboardType: [KeyboardAction: [KeySwipe]]] {
    hamsterConfiguration?.swipe?.keyboardSwipeMapping ?? [:]
  }

  /// 关闭划动显示文本
  var disableSwipeLabel: Bool {
    hamsterConfiguration?.keyboard?.disableSwipeLabel ?? false
  }

  /// 上划显示在左侧
  var upSwipeOnLeft: Bool {
    hamsterConfiguration?.keyboard?.upSwipeOnLeft ?? true
  }

  /// 划动上下布局
  var swipeLabelUpAndDownLayout: Bool {
    hamsterConfiguration?.keyboard?.swipeLabelUpAndDownLayout ?? false
  }

  /// 划动上下不规则布局
  var swipeLabelUpAndDownIrregularLayout: Bool {
    hamsterConfiguration?.keyboard?.swipeLabelUpAndDownIrregularLayout ?? false
  }

  /// 自定义键盘
  var keyboards: [Keyboard] {
    hamsterConfiguration?.keyboards ?? []
  }

  /// 是否启用内嵌输入模式
  var enableEmbeddedInputMode: Bool {
    hamsterConfiguration?.keyboard?.enableEmbeddedInputMode ?? false
  }

  /// 是否开启划动分页
  var swipePaging: Bool {
    hamsterConfiguration?.toolbar?.swipePaging ?? true
  }

  /// Shift 状态锁定
  var lockShiftState: Bool {
    hamsterConfiguration?.keyboard?.lockShiftState ?? true
  }

  /// 光标回退
  func cursorBackOfSymbols(key: String) -> Bool {
    if hamsterConfiguration?.keyboard?.symbolsOfCursorBack?.contains(key) ?? false {
      return true
    }
    return false
  }

  /// 成对上屏符号
  func getPairSymbols(_ key: String) -> String {
    if let pairValue = hamsterConfiguration?.keyboard?.pairsOfSymbols?.first(where: { $0.hasPrefix(key) }) {
      return pairValue
    }
    return key
  }

  /// 返回主键盘
  func returnToPrimaryKeyboardOfSymbols(key: String) -> Bool {
    hamsterConfiguration?.keyboard?.symbolsOfReturnToMainKeyboard?.contains(key) ?? false
  }

  /// 划动阈值
  var distanceThreshold: CGFloat {
    CGFloat(hamsterConfiguration?.swipe?.distanceThreshold ?? 20)
  }

  /// 滑动角度正切阈值
  var tangentThreshold: CGFloat {
    hamsterConfiguration?.swipe?.tangentThreshold ?? 0.268
  }

  /// 长按延迟时间
  var longPressDelay: Double? {
    hamsterConfiguration?.swipe?.longPressDelay
  }

  // 是否启用空格加载文本
  var enableLoadingTextForSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.enableLoadingTextForSpaceButton ?? false
  }

  // 空格按钮加载文本
  // 配置为空时按键盘类型分流：中文键盘“空格”，其他键盘 "space"
  var loadingTextForSpaceButton: String {
    if let text = hamsterConfiguration?.keyboard?.loadingTextForSpaceButton, !text.isEmpty { return text }
    return defaultSpaceButtonText
  }

  // 空格按钮长显文本
  // 配置为空时按键盘类型分流：中文键盘“空格”，其他键盘 "space"
  var labelTextForSpaceButton: String {
    if let text = hamsterConfiguration?.keyboard?.labelTextForSpaceButton, !text.isEmpty { return text }
    return defaultSpaceButtonText
  }

  /// 空格键默认文字：中文键盘“空格”，其他键盘 "space"。点“中/英”切英文后由 SpaceContentView 订阅 asciiMode 实时改成 "space"。
  private var defaultSpaceButtonText: String {
    keyboardType.isChinese ? "空格" : "space"
  }

  // 空格按钮长显为当前输入方案
  // 当开启此选项后，labelForSpaceButton 设置的值无效
  var showCurrentInputSchemaNameForSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.showCurrentInputSchemaNameForSpaceButton ?? false
  }

  // 空格按钮加载文字显示当前输入方案
  // 当开启此选项后， loadingTextForSpaceButton 设置的值无效
  var showCurrentInputSchemaNameOnLoadingTextForSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.showCurrentInputSchemaNameOnLoadingTextForSpaceButton ?? false
  }

  var showUppercasedCharacterOnChineseKeyboard: Bool {
    // 液态玻璃（iOS 26 样式）：和系统一样显示小写字母。
    if isLiquidGlassEnabled { return false }
    // 豆包风格：和豆包一样显示大写字母。
    if isDoubaoStyleEnabled { return true }
    return hamsterConfiguration?.keyboard?.showUppercasedCharacterOnChineseKeyboard ?? true
  }

  var enableNineGridOfNumericKeyboard: Bool {
    // 豆包风格：26 键 / 九宫格的「123」都进数字九宫格（IMG_1427）。
    if isDoubaoStyleEnabled, deviceType == .phone, !isKeyboardFloating { return true }
    return hamsterConfiguration?.keyboard?.enableNineGridOfNumericKeyboard ?? false
  }

  var enableClassifySymbolicKeyboard: Bool {
    hamsterConfiguration?.keyboard?.enableSymbolKeyboard ?? false
  }

  var enableButtonUnderBorder: Bool {
    hamsterConfiguration?.keyboard?.enableButtonUnderBorder ?? true
  }
}

// MARK: - Public iOS/tvOS Properties

public extension KeyboardContext {
  /**
   The current trait collection's color scheme.

   当前特征集合中的配色方案。
   */
  var colorScheme: UIUserInterfaceStyle {
    traitCollection.userInterfaceStyle
  }

  /**
   The current keyboard appearance, with `.light` fallback.

   当前键盘外观，使用 `.light` 后备。
   */
  var keyboardAppearance: UIKeyboardAppearance {
    textDocumentProxy.keyboardAppearance ?? .default
  }
}

// MARK: - Public Properties

public extension KeyboardContext {
  /**
   The standard auto-capitalization type that will be used
   by the keyboard.

   键盘将使用的标准自动大写类型。

   This is by default fetched from the text document proxy
   for iOS and tvOS and is `.none` for all other platforms.
   You can set ``autocapitalizationTypeOverride`` to set a
   custom value that overrides the default one.

   默认情况下，iOS 和 tvOS 会从 documentProxy 获取该值，所有其他平台则为 `.none`。
   你可以设置 ``autocapitalizationTypeOverride`` 来设置一个覆盖默认值的自定义值。
   */
  var autocapitalizationType: KeyboardAutocapitalizationType? {
    autocapitalizationTypeOverride ?? textDocumentProxy.autocapitalizationType?.keyboardType
  }

  /**
   Whether or not the context specifies that we should use
   a dark color scheme.
   */
  var hasDarkColorScheme: Bool {
    colorScheme == .dark
  }

  /**
   Try to map the current ``locale`` to a keyboard locale.

   尝试将当前的 ``locale`` 映射到键盘的 locale。
   */
//  var keyboardLocale: KeyboardLocale? {
//    KeyboardLocale.allCases.first { $0.localeIdentifier == locale.identifier }
//  }
}

// MARK: - Public Functions

public extension KeyboardContext {
  /**
   Whether or not the context has multiple locales.

   上下文是否有多个本地语言。
   */
//  var hasMultipleLocales: Bool {
//    locales.count > 1
//  }

  /**
   Whether or not the context has a certain locale.

   上下文是否具有特定的语言。
   */
//  func hasKeyboardLocale(_ locale: KeyboardLocale) -> Bool {
//    self.locale.identifier == locale.localeIdentifier
//  }

  /**
   Whether or not the context has a certain keyboard type.

   是否有特定的键盘类型。
   */
  func hasKeyboardType(_ type: KeyboardType) -> Bool {
    keyboardType == type
  }

  /**
   Select the next locale in ``locales``, depending on the
   ``locale``. If ``locale`` is last in ``locales`` or not
   in the list, the first list locale is selected.

   根据 ``locale`` 选择 ``locales`` 中的下一个本地语言。如果 ``locale`` 是 ``locales`` 中的最后一个或不在列表中，则选择列表中的第一个 locale。
   */
//  func selectNextLocale() {
//    let fallback = locales.first ?? locale
//    guard let currentIndex = locales.firstIndex(of: locale) else { return locale = fallback }
//    let nextIndex = currentIndex.advanced(by: 1)
//    guard locales.count > nextIndex else { return locale = fallback }
//    locale = locales[nextIndex]
//  }

  /**
   Set ``keyboardType`` to the provided `type`.

   设置键盘类型
   */
  func setKeyboardType(_ type: KeyboardType) {
    // 任何一次显式切换（用户手动切、输入框类型适配等）都算数：
    // 初始类型不再是「无配置默认」，之后的配置改判不得覆盖它。
    keyboardTypeIsUnconfiguredDefault = false
    if type.isPrimaryKeyboard(keyboards) {
      // 切换回 selectKeyboard 时，清空键盘 stack
      if type == selectKeyboard {
        primaryKeyboardStack.removeAll()
      } else if primaryKeyboardStack.isEmpty {
        primaryKeyboardStack.append(type)
      } else if let popLastType = primaryKeyboardStack.last, popLastType != type {
        primaryKeyboardStack.append(type)
      }
    }
    keyboardType = type
    keyboardTypeSubject.send(type)
  }

  /// 3.2.39: 恢复上次键盘消失时记住的布局（App Group）。
  /// 豆包分支继续走自己的本地键盘设置，不碰；没有记录（首次安装）时不动，
  /// 保持配置默认（中文九宫格）。恢复后清掉「无配置默认」标记，防止配置改判覆盖。
  func restoreLastKeyboardTypeIfNeeded(defaults: UserDefaults = .hamster) {
    guard !isDoubaoStyleEnabled else { return }
    guard let saved: KeyboardType = KeyboardLayoutPersistence.load(from: defaults) else { return }
    keyboardTypeIsUnconfiguredDefault = false
    guard saved != keyboardType else { return }
    keyboardType = saved
    keyboardTypeSubject.send(saved)
  }

  /// 3.2.39: 键盘消失时把当前布局存进 App Group（豆包分支不碰）。
  func saveLastKeyboardTypeIfNeeded(defaults: UserDefaults = .hamster) {
    guard !isDoubaoStyleEnabled else { return }
    KeyboardLayoutPersistence.save(keyboardType, to: defaults)
  }

  /// 配置在 context 初始化之后才就绪时，把「无配置默认」的初始类型改判
  /// 为配置指定的初始类型（本项目是中文九宫格）。只改判一次；
  /// 用户已显式切换过键盘、或配置仍没给出初始类型时什么都不做。
  /// 由控制器在引擎启动（本地准备已写好 hamster.plist 并重读配置）后调用。
  func refreshInitialKeyboardTypeFromConfiguration() {
    guard keyboardTypeIsUnconfiguredDefault else { return }
    guard let configured = hamsterConfiguration?.keyboard?.useKeyboardType?.keyboardType else { return }
    keyboardTypeIsUnconfiguredDefault = false
    guard configured != keyboardType else { return }
    keyboardType = configured
    keyboardTypeSubject.send(configured)
  }

  /// 返回主键盘
  func returnKeyboardType() -> KeyboardType {
    guard let type = primaryKeyboardStack.popLast() else { return selectKeyboard }
    return type
  }

  /**
   Set ``locale`` to the provided `locale`.

   设置当前语言
   */
//  func setLocale(_ locale: Locale) {
//    self.locale = locale
//  }

  /**
   Set ``locale`` to the provided keyboard `locale`.

   根据 KeyboardLocale 类型设置当前语言
   */
//  func setLocale(_ locale: KeyboardLocale) {
//    self.locale = locale.locale
//  }

  /**
   Set ``locales`` to the provided `locales`.
   */
//  func setLocales(_ locales: [Locale]) {
//    self.locales = locales
//  }

  /**
   Set ``locales`` to the provided keyboard `locales`.
   */
//  func setLocales(_ locales: [KeyboardLocale]) {
//    self.locales = locales.map { $0.locale }
//  }
}

// MARK: - iOS/tvOS syncing

extension KeyboardContext {
  /**
   Sync the context with the current state of the keyboard
   input view controller.

   将上下文与键盘输入视图控制器的当前状态同步。
   */
  func sync(with controller: KeyboardInputViewController) {
    DispatchQueue.main.async {
      self.syncAfterAsync(with: controller)
    }
  }

  /**
   Perform this after an async delay, to make sure that we
   have the latest information.

   将上下文与键盘输入视图控制器的当前状态同步。
   */
  func syncAfterAsync(with controller: KeyboardInputViewController) {
//    if hasDictationKey != controller.hasDictationKey {
//      hasDictationKey = controller.hasDictationKey
//    }
    if hasFullAccess != controller.hasFullAccess {
      hasFullAccess = controller.hasFullAccess
    }
    if needsInputModeSwitchKey != controller.needsInputModeSwitchKey {
      needsInputModeSwitchKey = controller.needsInputModeSwitchKey
    }
    if primaryLanguage != controller.primaryLanguage {
      primaryLanguage = controller.primaryLanguage
    }
    if interfaceOrientation != controller.orientation {
      interfaceOrientation = controller.orientation
    }

    let newPrefersAutocomplete = keyboardType.prefersAutocomplete && (textDocumentProxy.keyboardType?.prefersAutocomplete ?? true)
    if prefersAutocomplete != newPrefersAutocomplete {
      prefersAutocomplete = newPrefersAutocomplete
    }

    if screenSize != controller.screenSize {
      screenSize = controller.screenSize
    }

    if mainTextDocumentProxy === controller.mainTextDocumentProxy {} else {
      mainTextDocumentProxy = controller.mainTextDocumentProxy
    }
    if textDocumentProxy === controller.textDocumentProxy {} else {
      textDocumentProxy = controller.textDocumentProxy
    }
    if textInputMode != controller.textInputMode {
      textInputMode = controller.textInputMode
    }
    if traitCollection != controller.traitCollection {
      traitCollection = controller.traitCollection
    }
  }

  func syncAfterLayout(with controller: KeyboardInputViewController) {
    syncIsFloating(with: controller)
    if controller.orientation == interfaceOrientation { return }
    sync(with: controller)
  }

  /**
   Perform a sync to check if the keyboard is floating.
   */
  func syncIsFloating(with controller: KeyboardInputViewController) {
    let isFloating = controller.view.frame.width < screenSize.width / 2
    if isKeyboardFloating == isFloating { return }
    isKeyboardFloating = isFloating
  }
}

private extension UIInputViewController {
  var orientation: InterfaceOrientation {
    view.window?.screen.interfaceOrientation ?? .portrait
  }

  var screenSize: CGSize {
    view.window?.screen.bounds.size ?? .zero
  }
}

private extension KeyboardType {
  /// 检测键盘是否为主键盘类型，用于点击符号返回主键盘
  func isPrimaryKeyboard(_ customKeyboards: [Keyboard]) -> Bool {
    switch self {
    case .chinese, .alphabetic, .chineseNineGrid: return true
    case .custom(let name, _):
      if let keyboard = customKeyboards.first(where: { $0.name == name }) {
        return keyboard.isPrimary
      }
      return false
    default:
      return false
    }
  }
}
