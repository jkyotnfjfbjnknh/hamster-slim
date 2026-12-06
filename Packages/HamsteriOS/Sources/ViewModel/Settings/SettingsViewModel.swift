//
//  SettingViewModel.swift
//  Hamster
//
//  Created by morse on 2023/6/13.
//

import Combine
import HamsterKeyboardKit
import HamsterKit
import OSLog
import ProgressHUD
import UIKit

public class SettingsViewModel: ObservableObject {
  private var cancelable = Set<AnyCancellable>()
  private unowned let mainViewModel: MainViewModel
  private let rimeViewModel: RimeViewModel
  private let backupViewModel: BackupViewModel

  init(mainViewModel: MainViewModel, rimeViewModel: RimeViewModel, backupViewModel: BackupViewModel) {
    self.mainViewModel = mainViewModel
    self.rimeViewModel = rimeViewModel
    self.backupViewModel = backupViewModel

    // 回到前台时重新检查键盘状态（用户可能刚在系统设置里启用了键盘）。
    NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
      .sink { [weak self] _ in self?.tableReloadSubject.send(true) }
      .store(in: &cancelable)
  }

  public var enableColorSchema: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableColorSchema ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableColorSchema = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableColorSchema = newValue
    }
  }

  /// 键盘是否已启用：主 App 自己遍历 UITextInputMode.activeInputModes 查扩展 bundle id。
  /// UITextInputMode 没有公开的 identifier 属性，用 KVC 取 "identifier" 再比对。
  /// 本 App 走未签名 IPA 分发、不上架 App Store，可以用这招。
  /// （旧的心跳标记已删：无完全访问时键盘写不进组容器，那条路不通。）
  /// 3.2.15 修复：旧实现把 identifier 与写死的 bundle id 全等比对，侧载
  /// 安装时 SideStore 会重写 bundle id（团队标识缀在原 id 之后），名单里
  /// 的 id 与写死原文永远对不上、恒报未启用。判读逻辑改走
  /// KeyboardEnabledCheck：候选 id 以已安装 appex 的真实 id 为准，
  /// 并接受团队后缀形态。首页「键盘未启用」横幅与本页共用此判据。
  var isKeyboardEnabled: Bool {
    let identifiers = UITextInputMode.activeInputModes
      .compactMap { $0.value(forKey: "identifier") as? String }
    return KeyboardEnabledCheck.isEnabled(
      activeModeIdentifiers: identifiers,
      candidateBundleIDs: KeyboardEnabledCheck.candidateBundleIDs()
    )
  }

  var keyboardStatusText: String {
    isKeyboardEnabled ? "已启用" : "未启用"
  }

  /// 完全访问状态：读键盘每次弹出时写的记录（{是否开完全访问, 时间}）。
  /// 没有记录=没开过（最常见的情况），显示「未开启」；有「开」的记录显示「已开启」。
  /// 注意：关掉完全访问后键盘写不进组、更新不了记录，这行会继续显示旧的「已开启」和上次检测时间（已知限制，不绕路）。
  var fullAccessStatusText: String {
    guard let record = UserDefaults.hamster.fullAccessRecord else { return "未开启" }
    return record.value ? "已开启" : "未开启"
  }

  /// 上次检测时间的格式（例：2026年11月25日 17:30）。
  private static let fullAccessTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "yyyy年M月d日 HH:mm"
    return formatter
  }()

  /// “键盘”区 footer：完全访问开时附上次检测时间；其余文案按定的小字。
  var keyboardSectionFooter: String {
    var text = "键盘状态在每次回到本 App 时重新检查。未启用时：设置 → 通用 → 键盘 → 键盘 → 添加新键盘，选择耄耋输入法。"
    if let record = UserDefaults.hamster.fullAccessRecord, record.value {
      text += "完全访问已开启，上次检测 \(Self.fullAccessTimeFormatter.string(from: record.date))。"
    }
    text += "不开也能正常打字，只是可能没有按键震动。改了设置后弹一次键盘再回来看。"
    return text
  }

  /// 打开本 App 在系统设置里的页面，再手动进 通用 → 键盘 → 键盘 → 添加新键盘。
  /// iOS 不给第三方 App 直达键盘列表的公开入口，App-prefs 私有 scheme 在 iOS 27 上不可用。
  func openSystemSettings() {
    guard let url = URL.keyboardSettings else { return }
    _ = UIApplication.shared.open(url)
  }

  /// “键盘”区的构建（首页顶部）。状态行每次渲染都重新检查；
  /// 表格刷新时重建本区（新 id 才会让 cell 重新渲染状态行）。
  private func makeKeyboardSection() -> SettingSectionModel {
    SettingSectionModel(
      title: "键盘",
      footer: keyboardSectionFooter,
      items: [
        .init(
          icon: UIImage(systemName: "keyboard")!,
          text: "键盘状态",
          accessoryType: .none,
          type: .navigation,
          navigationLinkLabel: { [unowned self] in keyboardStatusText }
        ),
        .init(
          icon: UIImage(systemName: UserDefaults.hamster.fullAccessRecord?.value == true ? "lock.open" : "lock")!,
          text: "完全访问",
          accessoryType: .none,
          type: .navigation,
          navigationLinkLabel: { [unowned self] in fullAccessStatusText }
        ),
        .init(
          text: "打开系统设置",
          type: .button,
          buttonAction: { [unowned self] in
            openSystemSettings()
          }
        ),
      ])
  }

  /// 重建“键盘”区（表格刷新时调；新 id 才会让 cell 重新渲染状态行）。
  func rebuildKeyboardSection() {
    if let index = sections.firstIndex(where: { $0.title == "键盘" }) {
      sections[index] = makeKeyboardSection()
    }
  }


  var tableReloadSubject = PassthroughSubject<Bool, Never>()
  var tableReloadPublished: AnyPublisher<Bool, Never> {
    tableReloadSubject.eraseToAnyPublisher()
  }

  func reloadFavoriteButton() {
    let favoriteButtonSettings = getFavoriteButtons(buttons: UserDefaults.standard.getFavoriteButtons())
    guard !favoriteButtonSettings.isEmpty else { return }

    let sectionsContainerFavoriteButtons = sections[0].items[0].type == .button
    if sectionsContainerFavoriteButtons {
      sections[0].items = favoriteButtonSettings
    } else {
      sections = [SettingSectionModel(items: favoriteButtonSettings)] + sections
    }
  }

  func getFavoriteButtons(buttons: [FavoriteButton]) -> [SettingItemModel] {
    // 检测是否有收藏按钮，如果有则添加到初始化数据 settingsViewModel.sections 中
    // 注意：后续的动态变化将在 combine() 方法中，通过观测 UserDefaults.favoriteButtonSubject 值完成
    guard !buttons.isEmpty else { return [] }
    return buttons
      .compactMap {
        switch $0 {
        case .rimeDeploy: return SettingItemModel(
            text: "重新部署",
            type: .button,
            buttonAction: { [weak self] in
              guard let self = self else { return }
              await rimeViewModel.rimeDeploy()
              tableReloadSubject.send(true)
            },
            favoriteButton: .rimeDeploy
          )
        case .appBackup: return SettingItemModel(
            text: "应用备份",
            type: .button,
            buttonAction: { [weak self] in
              guard let self = self else { return }
              await backupViewModel.backup()
            },
            favoriteButton: .appBackup
          )
        }
      }
  }

  /// 设置选项
  public lazy var sections: [SettingSectionModel] = {
    let sections = [
      makeKeyboardSection(),
      SettingSectionModel(title: "输入相关", items: [
        .init(
          icon: UIImage(systemName: "highlighter")!.withTintColor(.yellow),
          text: "输入方案设置",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.inputSchema)
          }
        ),
        .init(
          icon: UIImage(systemName: "text.quote")!,
          text: "常用语",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.customPhrase)
          }
        ),
        .init(
          icon: UIImage(systemName: "folder")!,
          text: "文件管理",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.finder)
          }
        ),
      ]),
      SettingSectionModel(title: "键盘相关", items: [
        .init(
          icon: UIImage(systemName: "keyboard")!,
          text: "键盘设置",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.keyboardSettings)
          }
        ),
        .init(
          icon: UIImage(systemName: "slider.horizontal.3")!,
          text: "偏好设置",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.simplePreferences)
          }
        ),
        .init(
          icon: UIImage(systemName: "paintpalette")!,
          text: "键盘配色",
          accessoryType: .disclosureIndicator,
          navigationLinkLabel: { [unowned self] in enableColorSchema ? "启用" : "禁用" },
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.colorSchema)
          }
        ),
        .init(
          icon: UIImage(systemName: "speaker.wave.3")!,
          text: "震动反馈",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.feedback)
          }
        ),
      ]),
      SettingSectionModel(title: "同步与备份", items: [
        .init(
          icon: UIImage(systemName: "externaldrive.badge.timemachine")!,
          text: "软件备份",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.backup)
          }
        ),
        // 词库更新（3.2.15）：地址由用户自己在词库更新页填入，
        // App 不内置任何地址；不填则功能休眠、零网络调用。
        .init(
          icon: UIImage(systemName: "arrow.triangle.2.circlepath")!,
          text: "词库更新",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.dictUpdate)
          }
        ),
      ]),
      SettingSectionModel(title: "RIME", items: [
        .init(
          icon: UIImage(systemName: "r.square")!,
          text: "RIME",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.rime)
          }
        ),
      ]),
      .init(title: "关于", items: [
        .init(
          icon: UIImage(systemName: "info.circle")!,
          text: "关于",
          accessoryType: .disclosureIndicator,
          navigationAction: { [unowned self] in
            self.mainViewModel.subViewSubject.send(.about)
          }
        ),
      ]),
    ]
    return sections
  }()
}

extension SettingsViewModel {
  /// 启动加载数据
  func loadAppData() async throws {
    // PATCH: 仓1.0版本处理
    if let v1FirstRunning = UserDefaults.hamster._firstRunningForV1, v1FirstRunning == false {
      await ProgressHUD.animate("迁移 1.0 配置中……", interaction: false)

      var appConfig = HamsterAppDependencyContainer.shared.applicationConfiguration

      // 读取 1.0 配置参数
      _setupConfigurationForV1Update(configuration: &appConfig)

      // merge 1.0 配置参数
      var configuration = HamsterAppDependencyContainer.shared.configuration
      configuration = try configuration.merge(with: appConfig, uniquingKeysWith: { _, appConfig in appConfig })

      // 部署 RIME
      try rimeViewModel.rimeContext.deployment(configuration: &configuration)

      // 修改应用首次运行标志
      UserDefaults.standard.isFirstRunning = false

      /// 删除 V1 标识
      UserDefaults.hamster._removeFirstRunningForV1()

      HamsterAppDependencyContainer.shared.configuration = configuration
      HamsterAppDependencyContainer.shared.applicationConfiguration = appConfig

      await ProgressHUD.success("迁移完成", interaction: false, delay: 1.5)
      return
    }

    // 3.2.7：重签后换了 App Group（新组里没有部署产物）→ 自动重新部署一次，键盘才有 build；
    // 启动时若从旧组 / 沙盒镜像恢复了设置、常用语、词库备份，顺带提示。部署前后都把个人数据镜像到主 App 沙盒。
    if !UserDefaults.standard.isFirstRunning, !FileManager.appGroupHasDeployedBuild {
      let note = HamsterAppDependencyContainer.shared.personalDataRestoreNote
      await ProgressHUD.animate((note.map { $0 + "，" } ?? "") + "检测到应用组变化，正在重新部署……", interaction: false)
      var configuration = HamsterAppDependencyContainer.shared.configuration
      do {
        try rimeViewModel.rimeContext.deployment(configuration: &configuration)
        HamsterAppDependencyContainer.shared.configuration = configuration
        await ProgressHUD.success("部署完成", interaction: false, delay: 1.5)
      } catch {
        Logger.statistics.error("app group change redeploy error: \(error.localizedDescription)")
        await ProgressHUD.failed("重新部署失败，请到 RIME 页手动「重新部署」", interaction: false, delay: 3)
      }
      // 这次部署已按开关应用了整句语言模型，不用再走下面的 3.2.4 迁移部署。
      UserDefaults.standard.set(true, forKey: "hamster.grammarModel.deployed.v1")
      FileManager.mirrorPersonalDataToSandbox()
      return
    } else if let note = HamsterAppDependencyContainer.shared.personalDataRestoreNote {
      await ProgressHUD.success(note, interaction: false, delay: 2)
    }
    FileManager.mirrorPersonalDataToSandbox()

    // 3.2.4 整句语言模型（默认开）：已装过的设备升级后自动重新部署一次，
    // 让 rime_ice 用上键盘里自带的语法模型；首次安装走下面的首次部署，这里只记标记。
    let grammarMigrationKey = "hamster.grammarModel.deployed.v1"
    if UserDefaults.standard.isFirstRunning {
      UserDefaults.standard.set(true, forKey: grammarMigrationKey)
    } else if !UserDefaults.standard.bool(forKey: grammarMigrationKey) {
      UserDefaults.standard.set(true, forKey: grammarMigrationKey)
      if HamsterAppDependencyContainer.shared.configuration.rime?.enableGrammarModel ?? true {
        await ProgressHUD.animate("启用整句语言模型，正在重新部署……", interaction: false)
        var configuration = HamsterAppDependencyContainer.shared.configuration
        do {
          try rimeViewModel.rimeContext.deployment(configuration: &configuration)
          HamsterAppDependencyContainer.shared.configuration = configuration
          await ProgressHUD.success("部署完成", interaction: false, delay: 1.5)
        } catch {
          Logger.statistics.error("grammar model migration deploy error: \(error.localizedDescription)")
          await ProgressHUD.failed("重新部署失败，请到 RIME 页手动「重新部署」", interaction: false, delay: 3)
        }
      }
      return
    }

    // 判断应用是否首次运行
    guard UserDefaults.standard.isFirstRunning else { return }

    // 判断是否首次运行
    await ProgressHUD.animate("初次启动，需要编译输入方案，请耐心等待……", interaction: false)

    // 首次启动始化输入方案目录
    do {
      try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
      try FileManager.initSandboxBackupDirectory(override: true)
    } catch {
      Logger.statistics.error("rime init file directory error: \(error.localizedDescription)")
      throw error
    }

    var configuration = HamsterAppDependencyContainer.shared.configuration

    // 部署 RIME
    try rimeViewModel.rimeContext.deployment(configuration: &configuration)

    // TODO: 内置雾凇方案，将默认选择方案改为雾凇拼音
    let rimeSchema = RimeSchema(schemaId: "rime_ice", schemaName: "雾凇拼音")
    rimeViewModel.rimeContext.selectSchemas = [rimeSchema]
    rimeViewModel.rimeContext.currentSchema = rimeSchema

    // 修改应用首次运行标志
    UserDefaults.standard.isFirstRunning = false

    HamsterAppDependencyContainer.shared.configuration = configuration

    await ProgressHUD.success("部署完成", interaction: false, delay: 1.5)
  }

  /// 仓1.0迁移配置参数
  private func _setupConfigurationForV1Update(configuration: inout HamsterConfiguration) {
    if let _showKeyPressBubble = UserDefaults.hamster._showKeyPressBubble {
      configuration.keyboard?.displayButtonBubbles = _showKeyPressBubble
    }


    if let _enableKeyboardFeedbackHaptic = UserDefaults.hamster._enableKeyboardFeedbackHaptic {
      configuration.keyboard?.enableHapticFeedback = _enableKeyboardFeedbackHaptic
    }

    if let _showKeyboardDismissButton = UserDefaults.hamster._showKeyboardDismissButton {
      configuration.toolbar?.displayKeyboardDismissButton = _showKeyboardDismissButton
    }

    if let _showSemicolonButton = UserDefaults.hamster._showSemicolonButton {
      configuration.keyboard?.displaySemicolonButton = _showSemicolonButton
    }

    if let _showSpaceLeftButton = UserDefaults.hamster._showSpaceLeftButton {
      configuration.keyboard?.displaySpaceLeftButton = _showSpaceLeftButton
    }

    if let _spaceLeftButtonValue = UserDefaults.hamster._spaceLeftButtonValue {
      configuration.keyboard?.keyValueOfSpaceLeftButton = _spaceLeftButtonValue
    }

    if let _showSpaceRightButton = UserDefaults.hamster._showSpaceRightButton {
      configuration.keyboard?.displaySpaceRightButton = _showSpaceRightButton
    }

    if let _spaceRightButtonValue = UserDefaults.hamster._spaceRightButtonValue {
      configuration.keyboard?.keyValueOfSpaceRightButton = _spaceRightButtonValue
    }

    if let _showSpaceRightSwitchLanguageButton = UserDefaults.hamster._showSpaceRightSwitchLanguageButton {
      configuration.keyboard?.displayChineseEnglishSwitchButton = _showSpaceRightSwitchLanguageButton
    }

    if let _switchLanguageButtonInSpaceLeft = UserDefaults.hamster._switchLanguageButtonInSpaceLeft {
      configuration.keyboard?.chineseEnglishSwitchButtonIsOnLeftOfSpaceButton = _switchLanguageButtonInSpaceLeft
    }

    if let _rimeMaxCandidateSize = UserDefaults.hamster._rimeMaxCandidateSize {
      configuration.rime?.maximumNumberOfCandidateWords = _rimeMaxCandidateSize
    }

    if let _rimeCandidateTitleFontSize = UserDefaults.hamster._rimeCandidateTitleFontSize {
      configuration.toolbar?.candidateWordFontSize = _rimeCandidateTitleFontSize
    }

    if let _rimeCandidateCommentFontSize = UserDefaults.hamster._rimeCandidateCommentFontSize {
      configuration.toolbar?.candidateCommentFontSize = _rimeCandidateCommentFontSize
    }

    if let _candidateBarHeight = UserDefaults.hamster._candidateBarHeight {
      configuration.toolbar?.heightOfToolbar = _candidateBarHeight
    }

    if let _rimeSimplifiedAndTraditionalSwitcherKey = UserDefaults.hamster._rimeSimplifiedAndTraditionalSwitcherKey {
      configuration.rime?.keyValueOfSwitchSimplifiedAndTraditional = _rimeSimplifiedAndTraditionalSwitcherKey
    }

    if let _enableInputEmbeddedMode = UserDefaults.hamster._enableInputEmbeddedMode {
      configuration.keyboard?.enableEmbeddedInputMode = _enableInputEmbeddedMode
    }

    if let _enableKeyboardAutomaticallyLowercase = UserDefaults.hamster._enableKeyboardAutomaticallyLowercase {
      configuration.keyboard?.lockShiftState = !_enableKeyboardAutomaticallyLowercase
    }

    if let _rimeSimplifiedAndTraditionalSwitcherKey = UserDefaults.hamster._rimeSimplifiedAndTraditionalSwitcherKey {
      configuration.rime?.keyValueOfSwitchSimplifiedAndTraditional = _rimeSimplifiedAndTraditionalSwitcherKey
    }

    if let _keyboardSwipeGestureSymbol = UserDefaults.hamster._keyboardSwipeGestureSymbol {
      let translateShortCommand = { (name: String) -> ShortcutCommand? in
        if name.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#") {
          return ShortcutCommand(rawValue: name)
        }
        return nil
      }

      var keySwipeMap = [KeyboardAction: [KeySwipe]]()
      for (fullKey, fullValue) in _keyboardSwipeGestureSymbol {
        let value = fullValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { continue }

        var key = fullKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = String(key.removeLast())
        let action: KeyboardAction = .character(key.lowercased())

        var direction: KeySwipe.Direction
        switch suffix {
        case Self._SlideUp:
          direction = .up
        case Self._SlideDown:
          direction = .down
        case Self._SlideLeft:
          direction = .left
        case Self._SlideRight:
          direction = .right
        default: continue
        }

        var keySwipe: KeySwipe
        if let command = translateShortCommand(value) {
          keySwipe = KeySwipe(direction: direction, action: .shortCommand(command), label: .empty)
        } else {
          keySwipe = KeySwipe(direction: direction, action: .character(value), label: .empty)
        }

        if var value = keySwipeMap[action] {
          value.append(keySwipe)
          keySwipeMap[action] = value
        } else {
          keySwipeMap[action] = [keySwipe]
        }
      }

      let keys = keySwipeMap.map { key, value in Key(action: key, swipe: value) }
      if let index = configuration.swipe?.keyboardSwipe?.firstIndex(where: { $0.keyboardType?.isChinese ?? false }) {
        configuration.swipe?.keyboardSwipe?[index] = KeyboardSwipe(keyboardType: .chinese(.lowercased), keys: keys)
      } else {
        configuration.swipe?.keyboardSwipe?.append(KeyboardSwipe(keyboardType: .chinese(.lowercased), keys: keys))
      }
    }
  }
}

extension SettingsViewModel {
  static let _SlideUp = "↑" // 表示上滑 Upwards Arrow: https://www.compart.com/en/unicode/U+2191
  static let _SlideDown = "↓" // 表示下滑 Downwards Arrow: https://www.compart.com/en/unicode/U+2193
  static let _SlideLeft = "←" // 表示左滑 Leftwards Arrow: https://www.compart.com/en/unicode/U+2190
  static let _SlideRight = "→" // 表示右滑 Rightwards Arrow: https://www.compart.com/en/unicode/U+2192
}
