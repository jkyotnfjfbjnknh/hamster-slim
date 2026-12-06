//
//  SettingsViewController.swift
//
//  Created by morse on 2023/6/12.
//
//  3.2.5：首页改成豆包输入法 iOS 设置首页的样子（头部 App 图标 + 显示名、分区标题带小图标、
//  每项一张圆角卡片）。原 SettingsRootView（insetGrouped 表格）保留在工程里但不再使用。
//

import HamsterKit
import HamsterUIKit
import OSLog
import ProgressHUD
import UIKit

protocol SettingsViewModelFactory {
  func makeSettingsViewModel() -> SettingsViewModel
}

public class SettingsViewController: DoubaoFormViewController {
  // MARK: - properties

  private var settingsViewModel: SettingsViewModel
  private var rimeViewModel: RimeViewModel
  private var backupViewModel: BackupViewModel
  private var foregroundObserver: NSObjectProtocol?
  #if DEBUG
  private var didHandleDebugPage = false
  #endif

  override var topInset: CGFloat { 0 }

  init(settingsViewModel: SettingsViewModel, rimeViewModel: RimeViewModel, backupViewModel: BackupViewModel) {
    self.settingsViewModel = settingsViewModel
    self.rimeViewModel = rimeViewModel
    self.backupViewModel = backupViewModel
    super.init()
  }

  deinit {
    if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
  }

  private var mainViewModel: MainViewModel { HamsterAppDependencyContainer.shared.mainViewModel }

  /// 调试启动参数 -HamsterDebugPage <页面>（仅 Debug 构建，模拟器截图用）
  static var debugPage: String? {
    #if DEBUG
    return UserDefaults.standard.string(forKey: "HamsterDebugPage")
    #else
    return nil
    #endif
  }

  // MARK: 内容

  override func buildContent() {
    addView(DoubaoHomeHeaderView(
      title: DoubaoSettingsStore.appDisplayName,
      icon: DoubaoSettingsStore.appIcon,
      deployAction: { [weak self] in
        guard let self else { return }
        Task { @MainActor in
          await self.rimeViewModel.rimeDeploy()
          self.reloadContent()
        }
      }
    ), spacingAfter: 36)

    // 键盘未启用：顶部提示卡
    if !settingsViewModel.isKeyboardEnabled {
      addCard([
        DoubaoNavigationRow(
          title: "键盘未启用",
          subtitle: "设置 › 通用 › 键盘 › 键盘 › 添加新键盘，选择\(DoubaoSettingsStore.appDisplayName)",
          titleColor: DoubaoTheme.accent
        ) { [weak self] in
          self?.settingsViewModel.openSystemSettings()
        },
      ], spacingAfter: 26)
    }

    // 收藏按钮（RIME 页长按添加）
    let favorites = UserDefaults.standard.getFavoriteButtons()
    if !favorites.isEmpty {
      let rows: [UIView] = favorites.map { (button: FavoriteButton) -> UIView in
        switch button {
        case .rimeDeploy:
          return DoubaoNavigationRow(title: "重新部署", showsChevron: false, titleColor: DoubaoTheme.accent) { [weak self] in
            guard let self else { return }
            Task { @MainActor in await self.rimeViewModel.rimeDeploy() }
          }
        case .appBackup:
          return DoubaoNavigationRow(title: "应用备份", showsChevron: false, titleColor: DoubaoTheme.accent) { [weak self] in
            guard let self else { return }
            Task { @MainActor in await self.backupViewModel.backup() }
          }
        }
      }
      addCard(rows, separators: true, spacingAfter: 26)
    }

    let nav: (String, String?, SettingsSubView) -> DoubaoNavigationRow = { [weak self] title, subtitle, target in
      DoubaoNavigationRow(title: title, subtitle: subtitle) {
        self?.mainViewModel.navigation(target)
      }
    }

    addSectionTitle("键盘输入", symbol: "keyboard")
    addNavigationCards([
      nav("键盘类型", "9键、26键、自定义键盘", .keyboardType),
      nav("布局与显示", "豆包风格、键盘高度、候选个数、配色等", .layoutDisplay),
      nav("模糊拼音", "设置打字习惯，如 z=zh in=ing n=l", .fuzzyPinyin),
      nav("输入推荐", "整句语言模型、表情候选", .inputRecommend),
      nav("按键反馈", "按键声音、按键振动、按键气泡", .feedback),
      nav("快捷格式输入", "数字英文前后加空格", .quickFormat),
    ], spacingAfter: 35)

    addSectionTitle("辅助输入", symbol: "doc.text")
    addNavigationCards([
      nav("常用语", nil, .customPhrase),
      nav("词库管理", nil, .dictionary),
    ], spacingAfter: 35)

    addSectionTitle("隐私与权限", symbol: "lock")
    addNavigationCards([
      nav("输入模式与信息保护", "离线模式，应用权限清单等", .privacyMode),
      nav("系统权限设置", nil, .systemPermission),
    ], spacingAfter: 35)

    addSectionTitle("更多", symbol: "ellipsis.circle")
    addNavigationCards([
      nav("输入方案", nil, .inputSchema),
      nav("RIME", "重新部署、重置、日志", .rime),
      nav("文件管理", nil, .finder),
      nav("软件备份", nil, .backup),
      nav("调试选项", nil, .debugOptions),
      nav("关于", nil, .about),
    ], spacingAfter: 0)
  }

  // MARK: 生命周期

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "输入法设置"
    foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
      self?.reloadContent()
    }
  }

  override public func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.setNavigationBarHidden(true, animated: animated)
  }

  override public func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    navigationController?.setNavigationBarHidden(false, animated: animated)
  }

  override public func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    // App 内更新检查（公开仓库 Releases API，无 token；一天最多查一次、同一版本只提醒一次）。
    // 模拟器截图（-HamsterDebugPage）时跳过。
    if Self.debugPage == nil {
      AppUpdateChecker.shared.checkAndPromptIfNeeded(from: self)
    }
    Task {
      do {
        try await self.settingsViewModel.loadAppData()
      } catch {
        ProgressHUD.failed("导入数据异常：\(error.localizedDescription)", interaction: false, delay: 3)
        Logger.statistics.error("load app data error: \(error)")
      }
    }
    #if DEBUG
    if !didHandleDebugPage, let page = Self.debugPage {
      didHandleDebugPage = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
        guard let self else { return }
        if page == "homeBottom" {
          self.view.layoutIfNeeded()
          let bottom = max(0, self.scrollView.contentSize.height - self.scrollView.bounds.height + self.scrollView.adjustedContentInset.bottom)
          self.scrollView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        } else if let subView = SettingsSubView(rawValue: page) {
          self.mainViewModel.navigation(subView)
        }
      }
    }
    #endif
  }
}

/// 首页头部：App 图标（圆形 42pt）+ 显示名（22pt 中粗），右侧圆按钮 = 重新部署
final class DoubaoHomeHeaderView: UIView {
  private let deployAction: () -> Void

  init(title: String, icon: UIImage?, deployAction: @escaping () -> Void) {
    self.deployAction = deployAction
    super.init(frame: .zero)

    let iconView = UIImageView(image: icon ?? UIImage(systemName: "keyboard.fill"))
    iconView.contentMode = icon == nil ? .center : .scaleAspectFill
    iconView.tintColor = .white
    iconView.backgroundColor = icon == nil ? DoubaoTheme.accent : .clear
    iconView.layer.cornerRadius = 21
    iconView.layer.borderWidth = 1.5
    iconView.layer.borderColor = UIColor.white.cgColor
    iconView.clipsToBounds = true
    iconView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(iconView)

    let label = UILabel()
    label.text = title
    label.font = DoubaoTheme.homeTitleFont
    label.textColor = DoubaoTheme.title
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)

    let button = UIButton(type: .system)
    button.setImage(UIImage(systemName: "arrow.triangle.2.circlepath", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)), for: .normal)
    button.tintColor = DoubaoTheme.title
    button.backgroundColor = DoubaoTheme.headerButton
    button.layer.cornerRadius = 17
    button.accessibilityLabel = "重新部署"
    button.addTarget(self, action: #selector(deployTapped), for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false
    addSubview(button)

    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 44),
      iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
      iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 42),
      iconView.heightAnchor.constraint(equalToConstant: 42),
      label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -10),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.centerYAnchor.constraint(equalTo: centerYAnchor),
      button.widthAnchor.constraint(equalToConstant: 34),
      button.heightAnchor.constraint(equalToConstant: 34),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func deployTapped() {
    deployAction()
  }
}
