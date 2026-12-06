//
//  AppGroupResolver.swift
//
//  运行时自动选 App Group：重签证书不带原 group 时，主 App 与键盘扩展
//  各自读自己 bundle 里的 embedded.mobileprovision，从描述文件的
//  application-groups 里挑一个真正能用的组，保证两端选到同一个组。
//  全都失败才退回沙盒方案（见 FileManager.shareURL）。
//

import Foundation
import OSLog

/// 运行时 App Group 选择器（主 App 与键盘扩展共用，HamsterKit 内）。
public enum AppGroupResolver {
  /// 写死的首选组名（原 entitlements 里的组）。
  public static let preferredGroupName = HamsterConstants.appGroupName

  /// 描述文件里声明的组（embedded.mobileprovision → Entitlements → com.apple.security.application-groups）。
  /// 没有描述文件（如模拟器 / 本地直编）时为空。
  public static var provisionedGroups: [String] {
    readProvisionedGroups()
  }

  /// 候选顺序：写死的组优先，其余按字母排序、去重。
  public static var candidateGroups: [String] {
    var candidates = [preferredGroupName]
    for group in provisionedGroups.sorted() where group != preferredGroupName {
      candidates.append(group)
    }
    return candidates
  }

  /// 选中的组（名 + 容器 URL），进程内只算一次。
  /// 逐个试 containerURL，取第一个非 nil 的。
  private static let resolved: (name: String, url: URL)? = {
    for name in candidateGroups {
      if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) {
        Logger.statistics.info("App Group 已选：\(name)")
        return (name, url)
      }
    }
    Logger.statistics.warning("无可用 App Group，已退回沙盒；候选：\(candidateGroups)")
    return nil
  }()

  /// 调试/测试开关：置 true，或设环境变量 HAMSTER_FORCE_NO_APP_GROUP=1 时，
  /// 对外一律报「无可用组」，用来在模拟器/单测里强制走沙盒回退路径验证。
  /// 只挡对外取值，不改 resolved 本身的计算结果；正常运行不会置位。
  public static var forceUnavailable = false

  /// 开关是否生效（静态标志与环境变量任一命中即生效）。
  private static var forceUnavailableActive: Bool {
    forceUnavailable || ProcessInfo.processInfo.environment["HAMSTER_FORCE_NO_APP_GROUP"] == "1"
  }

  /// 调试/测试开关：置入一个目录后，对外一律报「组可用」且组容器就是它，
  /// 用来在模拟器/单测里复现组模式全链（模拟器里没有描述文件、真实组选不出来）。
  /// 静态变量直接置入，或设环境变量 HAMSTER_FORCE_APP_GROUP_DIR=<路径>
  /// （组名可用静态变量 forcedGroupName / 环境变量 HAMSTER_FORCE_APP_GROUP_NAME 覆盖）。
  /// 优先级高于 forceUnavailable；只挡对外取值，不改 resolved 本身的计算结果；
  /// 正常运行永不置位。注意：必须在本进程任何 AppGroupResolver 对外取值 /
  /// UserDefaults.hamster 访问之前置入（UserDefaults.hamster 是 static let，
  /// 首访时按当时的组名定死 suite）。
  public static var forceGroupURL: URL?
  public static var forcedGroupName = "group.hamster.test.forced"

  /// 当前生效的强制组（静态变量优先，其次环境变量）；未置位时为 nil。
  private static var forcedGroup: (name: String, url: URL)? {
    if let url = forceGroupURL {
      return (name: forcedGroupName, url: url)
    }
    let env = ProcessInfo.processInfo.environment
    if let dir = env["HAMSTER_FORCE_APP_GROUP_DIR"], !dir.isEmpty {
      return (name: env["HAMSTER_FORCE_APP_GROUP_NAME"] ?? forcedGroupName,
              url: URL(fileURLWithPath: dir, isDirectory: true))
    }
    return nil
  }

  /// 选中的组名；全失败时为 nil（退回沙盒）。
  public static var resolvedGroupName: String? {
    if let forced = forcedGroup { return forced.name }
    return forceUnavailableActive ? nil : resolved?.name
  }

  /// 选中的组容器 URL；全失败时为 nil（退回沙盒）。
  public static var resolvedGroupURL: URL? {
    if let forced = forcedGroup { return forced.url }
    return forceUnavailableActive ? nil : resolved?.url
  }

  /// 是否有可用组。
  public static var isAvailable: Bool {
    if forcedGroup != nil { return true }
    return !forceUnavailableActive && resolved != nil
  }

  /// 关于页展示用：组名 + 是否可用。
  public static var displayText: String {
    if let name = resolvedGroupName {
      return "\(name)（可用）"
    }
    return "不可用，已退回沙盒"
  }

  /// 读 Bundle.main 里的 embedded.mobileprovision（CMS 包着的 plist，
  /// 截取 <?xml 到 </plist> 解析），取 Entitlements 里的 application-groups。
  /// 扩展读的是自己 bundle 里的描述文件，与主 App 用同一套逻辑。
  private static func readProvisionedGroups() -> [String] {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let xmlStart = data.range(of: Data("<?xml".utf8)),
          let xmlEnd = data.range(of: Data("</plist>".utf8))
    else {
      return []
    }
    let plistData = data.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound)
    guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
          let entitlements = plist["Entitlements"] as? [String: Any],
          let groups = entitlements["com.apple.security.application-groups"] as? [String]
    else {
      return []
    }
    return groups
  }
}
