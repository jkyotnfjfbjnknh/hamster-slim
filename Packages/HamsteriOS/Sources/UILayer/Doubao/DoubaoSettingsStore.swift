//
//  DoubaoSettingsStore.swift
//
//  新设置页读写配置的统一入口（3.2.5）。沿用现有双写通道：
//  configuration（didSet 写组里 build/hamster.plist，键盘每次弹出重读）+ applicationConfiguration（部署时覆盖 yaml）。
//

import HamsterKeyboardKit
import HamsterKit
import UIKit

enum DoubaoSettingsStore {
  private static var container: HamsterAppDependencyContainer { HamsterAppDependencyContainer.shared }

  static func keyboard<T>(_ keyPath: WritableKeyPath<KeyboardConfiguration, T?>, default value: T) -> T {
    container.configuration.keyboard?[keyPath: keyPath] ?? value
  }

  static func setKeyboard<T>(_ keyPath: WritableKeyPath<KeyboardConfiguration, T?>, _ value: T) {
    container.configuration.keyboard?[keyPath: keyPath] = value
    container.applicationConfiguration.keyboard?[keyPath: keyPath] = value
  }

  static func rime<T>(_ keyPath: WritableKeyPath<RimeConfiguration, T?>, default value: T) -> T {
    container.configuration.rime?[keyPath: keyPath] ?? value
  }

  static func setRime<T>(_ keyPath: WritableKeyPath<RimeConfiguration, T?>, _ value: T) {
    container.configuration.rime?[keyPath: keyPath] = value
    container.applicationConfiguration.rime?[keyPath: keyPath] = value
  }

  // MARK: 按键反馈

  /// 振动滑杆五档：无 / 弱 / 适中 / 较强 / 强。
  /// 「无」= 关掉振动（与开关关一致）；弱…强 = 现有触感档位 1…4（档位 0「很轻」不再单独出现，旧值显示为「弱」）。
  /// 现有默认档位 3（轻而脆）落在「较强」。
  static let vibrationLabels = ["无", "弱", "适中", "较强", "强"]

  static var hapticEnabled: Bool {
    get { keyboard(\.enableHapticFeedback, default: false) }
    set { setKeyboard(\.enableHapticFeedback, newValue) }
  }

  static var hapticLevel: Int {
    get { min(max(keyboard(\.hapticFeedbackIntensity, default: 3), 0), 4) }
    set { setKeyboard(\.hapticFeedbackIntensity, min(max(newValue, 0), 4)) }
  }

  /// 当前振动滑杆档（0 = 无）
  static var vibrationStop: Int {
    hapticEnabled ? max(hapticLevel, 1) : 0
  }

  /// 拖动振动滑杆
  static func setVibrationStop(_ stop: Int) {
    if stop <= 0 {
      hapticEnabled = false
    } else {
      hapticLevel = min(stop, 4)
      hapticEnabled = true
    }
  }

  static var keySounds: Bool {
    get { keyboard(\.enableKeySounds, default: false) }
    set { setKeyboard(\.enableKeySounds, newValue) }
  }

  static var buttonBubbles: Bool {
    get { keyboard(\.displayButtonBubbles, default: true) }
    set { setKeyboard(\.displayButtonBubbles, newValue) }
  }

  // MARK: 快捷格式输入

  static var autoSpace: Bool {
    get { keyboard(\.autoSpaceBetweenCJKAndAlnum, default: false) }
    set { setKeyboard(\.autoSpaceBetweenCJKAndAlnum, newValue) }
  }

  // MARK: 模糊拼音

  static var fuzzyPinyin: [String] {
    get { rime(\.fuzzyPinyin, default: []) }
    set { setRime(\.fuzzyPinyin, newValue) }
  }

  // MARK: 清空个人词库

  /// 写新令牌（键盘下次弹出时删自己沙盒里的用户词库），同时删主 App 沙盒与组里的用户词库副本。
  static func clearPersonalDictionary() -> Int {
    setRime(\.userDictionaryResetToken, UUID().uuidString)
    var removed = FileManager.removeRimeUserDictionaries(in: FileManager.sandboxUserDataDirectory)
    removed += FileManager.removeRimeUserDictionaries(in: FileManager.appGroupUserDataDirectoryURL)
    // 3.2.7：词库备份（组里与主 App 镜像）一起删，免得以后被恢复回来。
    FileManager.removeUserDictionaryBackups()
    return removed
  }

  // MARK: 键盘类型

  static var useKeyboardTypeString: String {
    keyboard(\.useKeyboardType, default: "chinese")
  }

  static func setUseKeyboardType(_ type: KeyboardType) {
    let value = type.yamlString
    guard !value.isEmpty else { return }
    setKeyboard(\.useKeyboardType, value)
  }

  /// 已导入的自定义键盘
  static var customKeyboards: [Keyboard] {
    container.configuration.keyboards ?? []
  }

  // MARK: App 信息

  /// 首页标题：读 App 自己的显示名（现为「耄耋输入法」），不写死
  static var appDisplayName: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
      ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
      ?? "仓输入法"
  }

  /// App 图标（取 Info.plist 里的主图标）
  static var appIcon: UIImage? {
    if let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any],
       let primary = icons["CFBundlePrimaryIcon"] as? [String: Any]
    {
      if let files = primary["CFBundleIconFiles"] as? [String] {
        for name in files.reversed() {
          if let image = UIImage(named: name) { return image }
        }
      }
      if let name = primary["CFBundleIconName"] as? String, let image = UIImage(named: name) {
        return image
      }
    }
    return UIImage(named: "AppIcon")
  }
}
