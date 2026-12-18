//
//  DoubaoPages.swift
//
//  仿豆包输入法设置页的各个子页面（3.2.5）。
//  只仿外观布局；功能全部是本机已有的离线功能，没有对应功能的豆包页面（语音、智能联想、超级互传、
//  剪贴板、电脑版、帮助与反馈、账号）一律不做。
//

import HamsterKeyboardKit
import HamsterKit
import OSLog
import ProgressHUD
import UIKit

enum DoubaoPages {
  /// 新页面的工厂（MainViewController 按 SettingsSubView 调用）
  @MainActor
  static func makeViewController(for subView: SettingsSubView) -> UIViewController? {
    switch subView {
    case .keyboardType: return DoubaoKeyboardTypeViewController()
    case .layoutDisplay: return DoubaoLayoutDisplayViewController()
    case .fuzzyPinyin: return DoubaoFuzzyPinyinViewController()
    case .inputRecommend: return DoubaoInputRecommendViewController()
    case .feedback: return DoubaoKeyFeedbackViewController()
    case .quickFormat: return DoubaoQuickFormatViewController()
    case .dictionary: return DoubaoDictionaryViewController()
    case .privacyMode: return DoubaoPrivacyModeViewController()
    case .systemPermission: return DoubaoSystemPermissionViewController()
    case .pasteboardHint: return DoubaoPasteboardHintViewController()
    case .debugOptions: return DoubaoDebugOptionsViewController()
    case .dictUpdate: return DoubaoDictUpdateViewController()
    case .aiPolish: return DoubaoAIPolishViewController()
    default: return nil
    }
  }
}

// MARK: - 键盘类型

final class DoubaoKeyboardTypeViewController: DoubaoFormViewController {
  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "键盘类型"
  }

  private struct Option {
    let title: String
    let type: KeyboardType
    let kind: DoubaoMiniKeyboardView.Kind
  }

  override func buildContent() {
    var options: [Option] = [
      Option(title: "拼音9键", type: .chineseNineGrid, kind: .nineGrid),
      Option(title: "拼音26键", type: .chinese(.lowercased), kind: .qwerty),
    ]
    for keyboard in DoubaoSettingsStore.customKeyboards {
      options.append(Option(title: keyboard.name, type: keyboard.type, kind: .qwerty))
    }
    let current = DoubaoSettingsStore.useKeyboardTypeString

    let card = UIView()
    card.backgroundColor = DoubaoTheme.card
    card.layer.cornerRadius = DoubaoTheme.cardRadius
    card.layer.cornerCurve = .continuous

    let header = UILabel()
    header.text = "主键盘选择"
    header.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
    header.textColor = DoubaoTheme.title
    header.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(header)
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
      header.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 17),
    ])

    // 两列网格：左列贴左 20pt，右列贴右 20pt；缩略图 146×91，下面 27pt 处是单选圈 + 名称
    var previousBottom: NSLayoutYAxisAnchor = header.bottomAnchor
    var firstRow = true
    var rowIndex = 0
    while rowIndex * 2 < options.count {
      let rowOptions = Array(options[(rowIndex * 2) ..< min(rowIndex * 2 + 2, options.count)])
      var rowBottom: NSLayoutYAxisAnchor?
      for (column, option) in rowOptions.enumerated() {
        let selected = option.type.yamlString == current
        let cell = DoubaoKeyboardTypeCell(title: option.title, kind: option.kind, isSelected: selected) { [weak self] in
          DoubaoSettingsStore.setUseKeyboardType(option.type)
          self?.reloadContent()
        }
        cell.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cell)
        var constraints = [
          cell.topAnchor.constraint(equalTo: previousBottom, constant: firstRow ? 23 : 18),
          cell.widthAnchor.constraint(equalToConstant: 160),
        ]
        if column == 0 {
          constraints.append(cell.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 17))
        } else {
          constraints.append(cell.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20))
        }
        NSLayoutConstraint.activate(constraints)
        rowBottom = cell.bottomAnchor
      }
      if let rowBottom { previousBottom = rowBottom }
      firstRow = false
      rowIndex += 1
    }
    previousBottom.constraint(equalTo: card.bottomAnchor, constant: -26).isActive = true
    addView(card, spacingAfter: 12)

    addFootnote("拼音9键、拼音26键是内置键盘；在「键盘详细设置 › 键盘布局」里导入的自定义键盘也会出现在这里。手写、笔画、双拼、五笔键盘暂不提供。")
  }
}

/// 键盘类型网格里的一格：缩略图 + 单选圈 + 名称
final class DoubaoKeyboardTypeCell: DoubaoPressableRow {
  init(title: String, kind: DoubaoMiniKeyboardView.Kind, isSelected: Bool, action: @escaping () -> Void) {
    super.init(action: action)
    let preview = DoubaoMiniKeyboardView(kind: kind)
    preview.translatesAutoresizingMaskIntoConstraints = false
    addSubview(preview)

    let border = UIView()
    border.isUserInteractionEnabled = false
    border.layer.cornerRadius = 9
    border.layer.cornerCurve = .continuous
    border.layer.borderWidth = isSelected ? 2 : 0
    border.layer.borderColor = DoubaoTheme.accent.cgColor
    border.translatesAutoresizingMaskIntoConstraints = false
    addSubview(border)

    let radio = DoubaoRadioView(isSelected: isSelected)
    addSubview(radio)
    let label = UILabel()
    label.text = title
    label.font = UIFont.systemFont(ofSize: 16, weight: .regular)
    label.textColor = isSelected ? DoubaoTheme.accent : DoubaoTheme.optionText
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.7
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)

    NSLayoutConstraint.activate([
      preview.topAnchor.constraint(equalTo: topAnchor, constant: 0),
      preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
      preview.widthAnchor.constraint(equalToConstant: 146),
      preview.heightAnchor.constraint(equalToConstant: 91),
      border.topAnchor.constraint(equalTo: preview.topAnchor, constant: -3),
      border.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: 3),
      border.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: -3),
      border.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 3),
      radio.centerYAnchor.constraint(equalTo: preview.bottomAnchor, constant: 27.5),
      radio.leadingAnchor.constraint(equalTo: leadingAnchor),
      label.centerYAnchor.constraint(equalTo: radio.centerYAnchor),
      label.leadingAnchor.constraint(equalTo: radio.trailingAnchor, constant: 8),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
      bottomAnchor.constraint(equalTo: radio.bottomAnchor, constant: 2),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isHighlighted: Bool {
    didSet { alpha = isHighlighted ? 0.6 : 1 }
  }
}

// MARK: - 布局与显示

final class DoubaoLayoutDisplayViewController: DoubaoFormViewController {
  private let preferences = HamsterAppDependencyContainer.shared.simplePreferencesViewModel

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "布局与显示"
  }

  override func buildContent() {
    addGroupTitle("键盘外观")
    addCard([
      DoubaoSwitchRow(title: "豆包风格", subtitle: "按豆包输入法 26 键的样子排版和配色", isOn: preferences.doubaoStyle) { [weak self] on in
        guard let self else { return }
        preferences.doubaoStyle = on
        if on, preferences.liquidGlassStyle { preferences.liquidGlassStyle = false }
        reloadContent()
      },
      DoubaoSwitchRow(
        title: "液态玻璃样式",
        subtitle: SimplePreferencesViewModel.supportsLiquidGlass ? "实验性，与豆包风格二选一" : "需要 iOS 26 及以上",
        isOn: preferences.liquidGlassStyle && !preferences.doubaoStyle,
        isEnabled: SimplePreferencesViewModel.supportsLiquidGlass
      ) { [weak self] on in
        guard let self else { return }
        preferences.liquidGlassStyle = on
        if on, preferences.doubaoStyle { preferences.doubaoStyle = false }
        reloadContent()
      },
    ], spacingAfter: 24)

    // 键盘高度 80%–130%，5% 一档
    addGroupTitle("键盘高度")
    let heightStops = Array(stride(from: 80, through: 130, by: 5))
    let heightIndex = heightStops.firstIndex(of: Int(preferences.keyboardHeightPercent)) ?? 4
    let heightHeader = DoubaoCardHeaderRow(title: "键盘高度", value: "\(heightStops[heightIndex])%")
    let heightSlider = DoubaoStepSlider(stops: heightStops.count, index: heightIndex)
    heightSlider.onChanging = { index in heightHeader.valueLabel?.text = "\(heightStops[index])%" }
    heightSlider.onChanged = { [weak self] index in
      self?.preferences.keyboardHeightPercent = Double(heightStops[index])
    }
    addCard([heightHeader, DoubaoSliderRow(slider: heightSlider, top: 2, bottom: 12)], spacingAfter: 8)
    addFootnote("只改按键行高，横竖屏都生效；键盘下次弹出时生效。", spacingAfter: 24)

    // 候选个数 50–500，50 一档
    addGroupTitle("候选")
    let candidateStops = Array(stride(from: 50, through: 500, by: 50))
    let current = preferences.maximumNumberOfCandidateWords
    let candidateIndex = candidateStops.firstIndex(of: current) ?? candidateStops.enumerated().min(by: { abs($0.element - current) < abs($1.element - current) })?.offset ?? 1
    let candidateHeader = DoubaoCardHeaderRow(title: "候选个数", value: "\(candidateStops[candidateIndex])")
    let candidateSlider = DoubaoStepSlider(stops: candidateStops.count, index: candidateIndex)
    candidateSlider.onChanging = { index in candidateHeader.valueLabel?.text = "\(candidateStops[index])" }
    candidateSlider.onChanged = { [weak self] index in
      self?.preferences.maximumNumberOfCandidateWords = candidateStops[index]
    }
    addCard([candidateHeader, DoubaoSliderRow(slider: candidateSlider, top: 2, bottom: 12)], spacingAfter: 24)

    addGroupTitle("更多")
    let colorEnabled = HamsterAppDependencyContainer.shared.settingsViewModel.enableColorSchema
    addCard([
      DoubaoNavigationRow(title: "键盘配色", value: colorEnabled ? "启用" : "禁用") { [weak self] in
        self?.push(HamsterAppDependencyContainer.shared.makeKeyboardColorViewController())
      },
    ])
    addCard([
      DoubaoNavigationRow(title: "键盘详细设置", subtitle: "按键、划动、符号、工具栏、空格、键盘布局等") { [weak self] in
        self?.push(HamsterAppDependencyContainer.shared.makeKeyboardSettingsViewController())
      },
    ])
  }
}

// MARK: - 模糊拼音

final class DoubaoFuzzyPinyinViewController: DoubaoFormViewController {
  private var original: [String] = []

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "模糊拼音"
    original = DoubaoSettingsStore.fuzzyPinyin.sorted()
  }

  override public func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    // 离开页面时有改动就自动重新部署（约半分钟）
    let now = DoubaoSettingsStore.fuzzyPinyin.sorted()
    if now != original {
      original = now
      redeployRime()
    }
  }

  private func row(_ option: FuzzyPinyinOption) -> DoubaoSwitchRow {
    DoubaoSwitchRow(title: option.title, isOn: DoubaoSettingsStore.fuzzyPinyin.contains(option.rawValue), compact: true) { on in
      var selected = DoubaoSettingsStore.fuzzyPinyin.filter { $0 != option.rawValue }
      if on { selected.append(option.rawValue) }
      DoubaoSettingsStore.fuzzyPinyin = FuzzyPinyinOption.allCases.map(\.rawValue).filter { selected.contains($0) }
    }
  }

  override func buildContent() {
    addGroupTitle("声母")
    addCard(FuzzyPinyinOption.allCases.filter(\.isInitial).map { row($0) }, spacingAfter: 24)
    addGroupTitle("韵母")
    addCard(FuzzyPinyinOption.allCases.filter { !$0.isInitial }.map { row($0) }, spacingAfter: 10)
    addFootnote("打开后两种读音互相通用，例如 z=zh 时输入 zi 也能出「知」。只对内置的雾凇拼音生效；离开本页时自动重新部署（约半分钟）。如果你在 rime_ice.custom.yaml 里自己改了 speller/algebra，以你的为准。")
  }
}

// MARK: - 输入推荐

final class DoubaoInputRecommendViewController: DoubaoFormViewController {
  private let preferences = HamsterAppDependencyContainer.shared.simplePreferencesViewModel

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "输入推荐"
  }

  override func buildContent() {
    addCard([
      DoubaoSwitchRow(title: "整句语言模型", subtitle: "用离线语法模型给整句排序，长句一次打对的更多", isOn: preferences.enableGrammarModel) { [weak self] on in
        guard let self, on != preferences.enableGrammarModel else { return }
        preferences.enableGrammarModel = on
        redeployRime()
      },
    ], spacingAfter: 8)
    addFootnote("万象 LTS 简体语法模型（作者 amzxyz，CC BY 4.0），随键盘安装、只读、完全离线。开关后自动重新部署（约半分钟）。", spacingAfter: 20)
    addCard([
      DoubaoSwitchRow(title: "表情候选", subtitle: "打字时把 Emoji 作为候选推荐", isOn: preferences.emojiCandidateEnabled) { [weak self] on in
        self?.preferences.emojiCandidateEnabled = on
      },
    ])
  }
}

// MARK: - 按键反馈

final class DoubaoKeyFeedbackViewController: DoubaoFormViewController {
  override var horizontalInset: CGFloat { 17 }
  override var topInset: CGFloat { -1.5 }

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "按键反馈"
  }

  override func buildContent() {
    // 声音：只有开关（系统按键音没有音量可调）
    let soundHeader = DoubaoCardHeaderRow(title: "声音", isOn: DoubaoSettingsStore.keySounds) { on in
      DoubaoSettingsStore.keySounds = on
    }
    addCard([soundHeader, DoubaoCardText("需开启「允许完全访问」，静音模式下听不到按键声音", top: 2, bottom: 18)])

    // 振动强度：开关 + 五档滑杆（无 / 弱 / 适中 / 较强 / 强）
    var slider: DoubaoStepSlider!
    let vibrationHeader = DoubaoCardHeaderRow(title: "振动强度", isOn: DoubaoSettingsStore.hapticEnabled) { on in
      DoubaoSettingsStore.hapticEnabled = on
      slider?.setIndex(DoubaoSettingsStore.vibrationStop, animated: true)
    }
    slider = DoubaoStepSlider(stops: 5, index: DoubaoSettingsStore.vibrationStop, labels: DoubaoSettingsStore.vibrationLabels)
    slider.onChanged = { stop in
      DoubaoSettingsStore.setVibrationStop(stop)
      vibrationHeader.toggle.setOn(stop > 0, animated: true)
    }
    addCard([vibrationHeader, DoubaoSliderRow(slider: slider, top: 0, bottom: 7)], spacingAfter: 8)
    addFootnote("振动同样需要在系统设置里给本键盘开启「允许完全访问」", spacingAfter: 14)

    // 26 键按键气泡
    let preview = DoubaoBubblePreviewView(showsBubble: DoubaoSettingsStore.buttonBubbles)
    let bubbleHeader = DoubaoCardHeaderRow(title: "26 键按键气泡", isOn: DoubaoSettingsStore.buttonBubbles) { on in
      DoubaoSettingsStore.buttonBubbles = on
      preview.showsBubble = on
    }
    let previewWrapper = DoubaoInsetView(content: preview, insets: UIEdgeInsets(top: 4, left: DoubaoTheme.cardPadding, bottom: 20, right: DoubaoTheme.cardPadding))
    addCard([bubbleHeader, previewWrapper])
  }
}

// MARK: - 快捷格式输入

final class DoubaoQuickFormatViewController: DoubaoFormViewController {
  private let preferences = HamsterAppDependencyContainer.shared.simplePreferencesViewModel

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "快捷格式输入"
  }

  override func buildContent() {
    addCard([
      DoubaoSwitchRow(title: "数字、英文前后加空格", subtitle: "打字输入时，在中文和数字、英文之间自动增加空格", isOn: DoubaoSettingsStore.autoSpace) { on in
        DoubaoSettingsStore.autoSpace = on
      },
    ])
    addCard([
      DoubaoSwitchRow(title: "中文标点用全角", subtitle: "关闭后中文数字/符号层的标点始终用半角", isOn: preferences.fullShapePunctuation) { [weak self] on in
        self?.preferences.fullShapePunctuation = on
      },
    ])
  }
}

// MARK: - 词库管理

final class DoubaoDictionaryViewController: DoubaoFormViewController {
  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "词库管理"
  }

  override func buildContent() {
    addCard([
      DoubaoDangerRow(title: "个人词库", actionTitle: "清空") { [weak self] in
        self?.confirmClear()
      },
    ], spacingAfter: 10)
    addFootnote("个人词库是输入法从你的打字中学到的词和词频（RIME 用户词典）。清空后不可恢复，键盘下次弹出时生效；内置词库和常用语不受影响。")
  }

  /// 两步确认
  private func confirmClear() {
    let first = UIAlertController(title: "清空个人词库？", message: "会删除输入法学到的所有词和词频，不可恢复。", preferredStyle: .alert)
    first.addAction(UIAlertAction(title: "取消", style: .cancel))
    first.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
      self?.confirmClearAgain()
    })
    present(first, animated: true)
  }

  private func confirmClearAgain() {
    let second = UIAlertController(title: "再确认一次", message: "确定要清空个人词库吗？此操作不能撤销。", preferredStyle: .alert)
    second.addAction(UIAlertAction(title: "取消", style: .cancel))
    second.addAction(UIAlertAction(title: "确认清空", style: .destructive) { _ in
      Task { @MainActor in
        let removed = DoubaoSettingsStore.clearPersonalDictionary()
        Logger.statistics.info("clear personal dictionary, removed \(removed) items in app")
        ProgressHUD.success("已清空，键盘下次弹出时生效", interaction: false, delay: 2)
      }
    })
    present(second, animated: true)
  }
}

// MARK: - 输入模式与信息保护

final class DoubaoPrivacyModeViewController: DoubaoFormViewController {
  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "输入模式与信息保护"
  }

  override func buildContent() {
    addGroupTitle("输入模式")
    addCard([
      DoubaoRadioRow(
        title: "离线输入模式",
        detail: "打字内容默认只在本机处理和学习。唯一例外是你在「AI 润色」页填写 Workers 地址后，主动点键盘九键的 AI 键时，会把光标前可见文本发往你填写的地址；未填地址时该功能休眠、不联网。没有语音转文字、智能联想等需要云端的功能。",
        isSelected: true,
        action: nil
      ),
    ], spacingAfter: 40)
    addNavigationCards([
      DoubaoNavigationRow(title: "应用权限清单") { [weak self] in
        self?.push(DoubaoPermissionListViewController())
      },
      DoubaoNavigationRow(title: "开源许可与署名") { [weak self] in
        self?.push(HamsterAppDependencyContainer.shared.makeOpenSourceViewController())
      },
    ], spacingAfter: 0)
  }
}

/// 应用权限清单（纯文字说明）
final class DoubaoPermissionListViewController: DoubaoFormViewController {
  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "应用权限清单"
  }

  override func buildContent() {
    let items: [(String, String)] = [
      ("允许完全访问（可选）", "用于按键振动和按键音、读取共享词库配置，以及九键 AI 润色（未开完全访问时 AI 键不可用）。不开也能正常打字；键盘始终使用自己的私有目录。"),
      ("网络", "主 App 只在你于「词库更新」页填入清单地址、并手动点「检查更新」时，才会按你填的地址下载词库包。键盘扩展只在你于「AI 润色」页填入 Workers 地址、并主动点九键 AI 键时，才把光标前可见文本发往该地址；未填地址或地址非法时 AI 键保持灰色、不发出请求。没有其他联网功能。"),
      ("文件", "只在你导入/导出输入方案、备份与恢复、文件管理时，访问你自己选择的文件。"),
    ]
    for (title, detail) in items {
      addCard([
        DoubaoNavigationRow(title: title, showsChevron: false, action: nil),
        DoubaoCardText(detail, top: -8, bottom: 16),
      ])
    }
  }
}

// MARK: - 系统权限设置

final class DoubaoSystemPermissionViewController: DoubaoFormViewController {
  private var observer: NSObjectProtocol?

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "系统权限设置"
    observer = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
      self?.reloadContent()
    }
  }

  deinit {
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }

  override func buildContent() {
    let settings = HamsterAppDependencyContainer.shared.settingsViewModel
    addCard([
      DoubaoNavigationRow(title: "键盘状态", value: settings.keyboardStatusText, showsChevron: false, action: nil),
      DoubaoNavigationRow(title: "完全访问", value: settings.fullAccessStatusText, showsChevron: false, action: nil),
    ], separators: true)
    addCard([
      DoubaoNavigationRow(title: "打开系统设置", titleColor: DoubaoTheme.accent) {
        settings.openSystemSettings()
      },
    ], spacingAfter: 10)
    addFootnote(settings.keyboardSectionFooter)
  }
}

// MARK: - 粘贴板提示（3.2.37）

final class DoubaoPasteboardHintViewController: DoubaoFormViewController {
  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "粘贴板提示"
  }

  override func buildContent() {
    let settings = HamsterAppDependencyContainer.shared.settingsViewModel
    addCard([
      DoubaoNavigationRow(
        title: "键盘弹出读粘贴板会触发系统确认框",
        subtitle: "「从其他 App 粘贴」永远是 iOS 系统设置，App 不能替用户切换。改成「允许」后不再弹窗。",
        showsChevron: false,
        action: nil
      ),
    ], spacingAfter: 10)
    addCard([
      DoubaoNavigationRow(title: "打开系统设置", titleColor: DoubaoTheme.accent) {
        settings.openSystemSettings()
      },
    ], spacingAfter: 10)
    addFootnote("在系统设置里找到「从其他 App 粘贴」并改为「允许」。该选项在系统第一次询问后才会出现；若设置页里还没有这一项，请先复制一段文字、弹出键盘点一次「允许」，再回来设置。")
  }
}

// MARK: - 调试选项

final class DoubaoDebugOptionsViewController: DoubaoFormViewController {
  private let preferences = HamsterAppDependencyContainer.shared.simplePreferencesViewModel

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "调试选项"
  }

  override func buildContent() {
    addCard([
      DoubaoSwitchRow(title: "显示弹出耗时", subtitle: "键盘弹出时显示从弹出到可打字的时间", isOn: preferences.showPopupLatency) { [weak self] on in
        self?.preferences.showPopupLatency = on
      },
    ], spacingAfter: 10)
    addFootnote("开启后，键盘每次弹出时会在键盘内显示「弹出耗时 x ms」，约 3 秒后消失。默认关闭。")
  }
}
