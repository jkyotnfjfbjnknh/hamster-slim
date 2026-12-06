//
//  DoubaoTheme.swift
//
//  主 App 设置页仿豆包输入法 iOS 设置页的外观（3.2.5）：颜色、字号、间距。
//  只仿外观布局，不使用豆包的代码和素材。深色取色来自同机截图（IMG_1407/1411–1417），浅色为自定。
//

import UIKit

enum DoubaoTheme {
  static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor {
    UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a)
  }

  static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
    UIColor { $0.userInterfaceStyle == .dark ? dark : light }
  }

  // MARK: 颜色

  /// 页面底色：深色纯黑，浅色 #F5F6F7
  static let pageBackground = dynamic(light: rgb(245, 246, 247), dark: .black)
  /// 卡片底色
  static let card = dynamic(light: .white, dark: rgb(30, 30, 30))
  /// 行按下态
  static let cardPressed = dynamic(light: rgb(229, 230, 233), dark: rgb(71, 71, 71))
  /// 卡片标题
  static let title = dynamic(light: rgb(26, 26, 26), dark: rgb(243, 243, 243))
  /// 卡片副标题 / 说明
  static let subtitle = dynamic(light: rgb(138, 138, 138), dark: rgb(137, 137, 137))
  /// 右侧箭头
  static let arrow = dynamic(light: rgb(179, 179, 179), dark: rgb(102, 102, 102))
  /// 首页分区标题（带小图标）
  static let sectionTitle = dynamic(light: rgb(26, 26, 26), dark: rgb(239, 239, 239))
  /// 子页分组标题
  static let groupTitle = dynamic(light: rgb(128, 128, 128), dark: rgb(169, 169, 169))
  /// 开关 / 单选 / 选中描边 / 选中文字
  static let accent = rgb(79, 131, 253)
  /// 滑杆填充
  static let sliderFill = rgb(2, 144, 255)
  /// 滑杆轨道
  static let sliderTrack = dynamic(light: rgb(226, 228, 233), dark: rgb(53, 53, 53))
  /// 刻度点
  static let tickDot = dynamic(light: rgb(200, 202, 207), dark: rgb(55, 55, 55))
  /// 刻度文字
  static let tickText = dynamic(light: rgb(140, 140, 140), dark: rgb(127, 127, 127))
  /// 危险红（清空）
  static let danger = rgb(246, 90, 78)
  /// 卡片内分隔线
  static let separator = dynamic(light: rgb(236, 237, 240), dark: rgb(43, 43, 43))
  /// 未选中单选圈
  static let radioOff = dynamic(light: rgb(200, 200, 204), dark: rgb(78, 78, 78))
  /// 键盘预览底色
  static let previewBackground = dynamic(light: rgb(226, 228, 233), dark: rgb(49, 49, 49))
  /// 键盘预览按键
  static let previewKey = dynamic(light: .white, dark: rgb(107, 107, 107))
  /// 键盘类型页小键盘底色 / 键色
  static let miniKeyboardBackground = dynamic(light: rgb(222, 224, 229), dark: rgb(42, 43, 45))
  static let miniKey = dynamic(light: .white, dark: rgb(100, 100, 102))
  static let miniFunctionKey = dynamic(light: rgb(196, 199, 206), dark: rgb(65, 66, 68))
  static let miniKeyText = dynamic(light: rgb(26, 26, 26), dark: rgb(235, 235, 235))
  /// 键盘类型页未选中的名称
  static let optionText = dynamic(light: rgb(110, 110, 110), dark: rgb(159, 159, 159))
  /// 滑杆拇指描边（浅色下白拇指放在白卡片上要有边）
  static let thumbBorder = dynamic(light: rgb(222, 223, 227), dark: .clear)
  /// 首页右上圆按钮底色
  static let headerButton = dynamic(light: .white, dark: rgb(44, 44, 46))

  // MARK: 字号（pt，按 iPhone 16 Pro Max 截图量得）

  static let homeTitleFont = UIFont.systemFont(ofSize: 22, weight: .semibold)
  static let sectionTitleFont = UIFont.systemFont(ofSize: 18, weight: .medium)
  static let groupTitleFont = UIFont.systemFont(ofSize: 13.5, weight: .regular)
  static let rowTitleFont = UIFont.systemFont(ofSize: 16, weight: .medium)
  static let rowSubtitleFont = UIFont.systemFont(ofSize: 13, weight: .regular)
  static let footnoteFont = UIFont.systemFont(ofSize: 13, weight: .regular)
  static let tickFont = UIFont.systemFont(ofSize: 12, weight: .regular)
  static let navTitleFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

  // MARK: 尺寸

  /// 卡片左右外边距
  static let cardInset: CGFloat = 20
  /// 卡片内左右边距
  static let cardPadding: CGFloat = 16
  /// 卡片圆角
  static let cardRadius: CGFloat = 13
  /// 首页卡片间距
  static let cardSpacing: CGFloat = 9

  /// 统一设置导航栏：页面底色、无阴影线、17pt 中粗标题、返回箭头用标题色。
  @MainActor
  static func apply(to navigationController: UINavigationController) {
    let appearance = UINavigationBarAppearance()
    appearance.configureWithOpaqueBackground()
    appearance.backgroundColor = pageBackground
    appearance.shadowColor = .clear
    appearance.titleTextAttributes = [
      .foregroundColor: title,
      .font: navTitleFont,
    ]
    let bar = navigationController.navigationBar
    bar.standardAppearance = appearance
    bar.scrollEdgeAppearance = appearance
    bar.compactAppearance = appearance
    bar.tintColor = title
  }

  /// 返回按钮只留「<」：iOS 26 的系统返回键带玻璃圆底，豆包没有，
  /// 所以子页改用自定义的左侧「<」按钮（去掉共享玻璃底），并保留右滑返回手势。
  @MainActor
  static func applyMinimalBackButton(to viewController: UIViewController) {
    let item = viewController.navigationItem
    item.backButtonDisplayMode = .minimal
    guard let nav = viewController.navigationController,
          let index = nav.viewControllers.firstIndex(of: viewController), index > 0
    else { return }
    let back = UIBarButtonItem(
      image: UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)),
      style: .plain,
      target: DoubaoBackAction.shared,
      action: #selector(DoubaoBackAction.pop(_:))
    )
    back.tintColor = title
    if #available(iOS 26.0, *) {
      back.hidesSharedBackground = true
    }
    item.leftBarButtonItem = back
    item.hidesBackButton = true
    DoubaoBackAction.shared.attach(to: nav)
  }
}

/// 自定义返回按钮的动作与右滑返回手势代理
@MainActor
final class DoubaoBackAction: NSObject, UIGestureRecognizerDelegate {
  static let shared = DoubaoBackAction()
  private var navigationControllers: [UINavigationController] = []

  func attach(to nav: UINavigationController) {
    navigationControllers.removeAll { $0 == nav }
    navigationControllers.append(nav)
    nav.interactivePopGestureRecognizer?.delegate = self
    nav.interactivePopGestureRecognizer?.isEnabled = true
  }

  @objc func pop(_ sender: UIBarButtonItem) {
    for nav in navigationControllers where nav.topViewController?.navigationItem.leftBarButtonItem === sender {
      nav.popViewController(animated: true)
      return
    }
  }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    for nav in navigationControllers where nav.interactivePopGestureRecognizer === gestureRecognizer {
      return nav.viewControllers.count > 1
    }
    return true
  }
}
