//
//  KeyboardEnabledCheck.swift
//  HamsterKit
//
//  「键盘是否已启用」的判读逻辑（3.2.15 修复）。
//
//  旧判据（3.2.13 起）：主 App 遍历 UITextInputMode.activeInputModes，
//  取每个 mode 的 identifier 与写死的扩展 bundle id
//  "dev.fuxiao.app.Hamster.HamsterKeyboard" 做全等比对。真机上键盘
//  明明已启用、能打字，这行却恒报未启用：侧载安装时 SideStore 会按
//  免费开发者账号重写 bundle id（在原 id 后追加团队标识一类），系统
//  名单里的 identifier 是重写后的 id，与写死原文永远对不上。
//
//  新判据：候选 id 不再只靠写死——优先读「已安装的本 App 包里
//  PlugIns/*.appex 的真实 CFBundleIdentifier」（安装时被重写成什么，
//  磁盘上就是什么），写死原文与「主 App id + .HamsterKeyboard」只作
//  回退；比对除全等外，还接受 mode identifier 以「候选 id + .」开头
//  （团队后缀正好落在原 id 之后）。纯逻辑、无 UIKit 依赖，可单测。
//

import Foundation

public enum KeyboardEnabledCheck {
  /// 工程里写定的键盘扩展 bundle id（未重写时的原文）
  public static let originalKeyboardBundleID = "dev.fuxiao.app.Hamster.HamsterKeyboard"

  /// 读已安装 App 包内键盘扩展的真实 bundle id（PlugIns 下第一个
  /// 名字带 Keyboard 的 .appex）；读不到返回 nil。
  public static func installedKeyboardBundleID(appBundleURL: URL) -> String? {
    let plugIns = appBundleURL.appendingPathComponent("PlugIns", isDirectory: true)
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: plugIns.path) else {
      return nil
    }
    let appexes = entries.filter { $0.hasSuffix(".appex") }.sorted()
    var fallback: String?
    for name in appexes {
      guard let bundleID = Bundle(url: plugIns.appendingPathComponent(name))?.bundleIdentifier else {
        continue
      }
      if name.contains("Keyboard") || bundleID.contains("Keyboard") {
        return bundleID
      }
      fallback = fallback ?? bundleID
    }
    return fallback
  }

  /// 候选 bundle id 集合（去重、保序）：已安装扩展的真实 id 优先，
  /// 其后是主 App id 推导值与写死原文。
  public static func candidateBundleIDs(
    appBundleURL: URL = Bundle.main.bundleURL,
    mainBundleID: String? = Bundle.main.bundleIdentifier
  ) -> [String] {
    var candidates: [String] = []
    func append(_ id: String?) {
      guard let id, !id.isEmpty, !candidates.contains(id) else { return }
      candidates.append(id)
    }
    append(installedKeyboardBundleID(appBundleURL: appBundleURL))
    if let mainBundleID {
      append(mainBundleID + ".HamsterKeyboard")
    }
    append(originalKeyboardBundleID)
    return candidates
  }

  /// 判读：任一 active input mode 的 identifier 全等于候选 id，
  /// 或以「候选 id + .」开头（侧载重写把团队标识缀在原 id 之后），即视为已启用。
  public static func isEnabled(activeModeIdentifiers: [String], candidateBundleIDs: [String]) -> Bool {
    for identifier in activeModeIdentifiers {
      for candidate in candidateBundleIDs {
        if identifier == candidate || identifier.hasPrefix(candidate + ".") {
          return true
        }
      }
    }
    return false
  }
}
