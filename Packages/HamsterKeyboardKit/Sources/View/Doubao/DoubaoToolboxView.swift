//
//  DoubaoToolboxView.swift
//
//  豆包风格「工具箱」面板：点工具栏左上角田字（四瓣）钮打开，盖住工具栏与键盘区。
//  按伊森同机真机截图 IMG_1425 / IMG_1426（iPhone 16 Pro Max，iOS 26，深色）照着排：
//  头部左「‹」圆钮（收起工具箱）、右侧头像（用本 App 图标）；两页、每页 4×2 圆角磁贴，下方页点，可左右滑动翻页。
//  第 1 页：语音输入、表情、键盘选择、智能整理、常用语、剪贴板、定制工具栏、手写找字
//  第 2 页：超级联想、翻译、繁体输入、键盘调节、单手模式、说完即发、更多设置、帮助与反馈
//  离线能做的接上本 App 已有功能；要联网 / 语音 / 账号 / 完全访问的只显示磁贴，点按短暂提示「离线版暂不支持」。
//  图标全部是 SF Symbols 或文字，不含豆包任何素材；几何见 DoubaoLayerMetrics。
//

import HamsterKit
import UIKit

final class DoubaoToolboxView: UIView, UIScrollViewDelegate, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  enum Tool: CaseIterable {
    case voice, emoji, keyboardSelect, smartTidy, phrases, clipboard, customizeToolbar, handwriting
    case superAssociate, translate, traditional, keyboardAdjust, oneHanded, sendAfterSpeak, moreSettings, help

    var title: String {
      switch self {
      case .voice: return "语音输入"
      case .emoji: return "表情"
      case .keyboardSelect: return "键盘选择"
      case .smartTidy: return "智能整理"
      case .phrases: return "常用语"
      case .clipboard: return "剪贴板"
      case .customizeToolbar: return "定制工具栏"
      case .handwriting: return "手写找字"
      case .superAssociate: return "超级联想"
      case .translate: return "翻译"
      case .traditional: return "繁体输入"
      case .keyboardAdjust: return "键盘调节"
      case .oneHanded: return "单手模式"
      case .sendAfterSpeak: return "说完即发"
      case .moreSettings: return "更多设置"
      case .help: return "帮助与反馈"
      }
    }

    /// 与截图图标形似的 SF Symbols（按顺序取第一个系统里有的）。「繁体输入」画文字「繁」。
    var symbolNames: [String] {
      switch self {
      case .voice: return ["mic"]
      case .emoji: return []
      case .keyboardSelect: return ["keyboard"]
      case .smartTidy: return ["pencil.and.scribble", "wand.and.stars", "sparkles"]
      case .phrases: return ["bolt.square", "bolt.horizontal.circle"]
      case .clipboard: return ["scissors"]
      case .customizeToolbar: return ["wand.and.stars.inverse", "wand.and.stars"]
      case .handwriting: return ["hand.point.up.left", "hand.draw"]
      case .superAssociate: return ["rays", "sun.max"]
      case .translate: return ["translate", "character.bubble"]
      case .traditional: return []
      case .keyboardAdjust: return ["arrow.up.and.down.square", "arrow.up.and.down"]
      case .oneHanded: return ["iphone.gen3", "iphone"]
      case .sendAfterSpeak: return ["paperplane"]
      case .moreSettings: return []
      case .help: return ["questionmark.circle"]
      }
    }

    /// 图标旋转（IMG_1425/1426：剪刀刀口朝上、纸飞机朝右）。
    var symbolRotation: CGFloat {
      switch self {
      case .clipboard: return -.pi / 2
      case .sendAfterSpeak: return .pi / 4
      default: return 0
      }
    }

    /// 离线版能用的（其余点按只提示）。
    var isAvailableOffline: Bool {
      switch self {
      case .emoji, .keyboardSelect, .phrases, .traditional, .keyboardAdjust, .moreSettings: return true
      default: return false
      }
    }

    static let pages: [[Tool]] = [
      [.voice, .emoji, .keyboardSelect, .smartTidy, .phrases, .clipboard, .customizeToolbar, .handwriting],
      [.superAssociate, .translate, .traditional, .keyboardAdjust, .oneHanded, .sendAfterSpeak, .moreSettings, .help],
    ]
  }

  enum Panel { case grid, emoji, keyboardSelect, phrases, keyboardAdjust }

  /// 键盘重建后（「键盘调节」拖完滑杆）重新打开到哪个面板。
  static var reopenPanel: Panel?

  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let onClose: () -> Void
  private var panel: Panel = .grid
  private var dark: Bool { keyboardContext.hasDarkColorScheme }

  private let backButton = UIButton(type: .custom)
  private let avatarView = UIImageView()
  private let titleLabel = UILabel()
  private let pagesView = UIScrollView()
  private var tileViews: [TileControl] = []
  private var dots: [UIView] = []
  private let toastLabel = PaddingLabel()
  private var toastSerial = 0
  private var subPanelView: UIView?
  private var emojiList: [String] = []
  private lazy var emojiCollection: UICollectionView = {
    let layout = UICollectionViewFlowLayout()
    layout.minimumInteritemSpacing = 0
    layout.minimumLineSpacing = 0
    let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
    view.backgroundColor = .clear
    view.dataSource = self
    view.delegate = self
    view.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
    view.showsVerticalScrollIndicator = false
    return view
  }()

  init(keyboardContext: KeyboardContext, actionHandler: KeyboardActionHandler, onClose: @escaping () -> Void) {
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    self.onClose = onClose
    super.init(frame: .zero)
    backgroundColor = .clear
    setupHeader()
    setupPages()
    setupToast()
    if let reopen = Self.reopenPanel {
      Self.reopenPanel = nil
      show(panel: reopen)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  // MARK: - 几何

  private var portraitWidth: CGFloat { keyboardContext.doubaoPortraitWidth }
  private var k: CGFloat { portraitWidth / 440 }
  private var vs: CGFloat {
    DoubaoLayerMetrics.verticalScale(rowHeight: KeyboardLayoutConfiguration.standard(for: keyboardContext).rowHeight, portraitWidth: portraitWidth)
  }
  private var toolbarHeight: CGFloat { keyboardContext.heightOfToolbar }
  /// 横屏时把豆包竖屏那块 440pt 宽的排布居中。
  private var contentOffsetX: CGFloat { max(0, (bounds.width - 440 * k) / 2) }

  // MARK: - 头部

  private func setupHeader() {
    backButton.setImage(DoubaoGlyphs.chevronLeftImage(), for: .normal)
    backButton.accessibilityLabel = "返回"
    backButton.addTarget(self, action: #selector(backTouchDown), for: .touchDown)
    backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
    backButton.addTarget(self, action: #selector(backTouchEnd), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    addSubview(backButton)

    avatarView.image = Self.appIcon()
    avatarView.contentMode = .scaleAspectFill
    avatarView.clipsToBounds = true
    avatarView.isUserInteractionEnabled = true
    avatarView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openApp)))
    addSubview(avatarView)

    titleLabel.font = UIFont.systemFont(ofSize: 16, weight: .medium)
    titleLabel.textAlignment = .center
    titleLabel.isHidden = true
    addSubview(titleLabel)
    applyColors()
  }

  /// 头像：本 App 图标（从宿主 App 包里读；读不到用系统人像图标）。
  static func appIcon() -> UIImage? {
    let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    if let appBundle = Bundle(url: appURL) {
      if let image = UIImage(named: "AppIcon", in: appBundle, compatibleWith: nil) { return image }
      var names = ["AppIcon60x60@3x.png", "AppIcon60x60@2x.png"]
      if let icons = appBundle.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any],
         let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
         let files = primary["CFBundleIconFiles"] as? [String]
      {
        names = files.reversed().flatMap { ["\($0)@3x.png", "\($0)@2x.png", "\($0).png"] } + names
      }
      for name in names {
        if let image = UIImage(contentsOfFile: appURL.appendingPathComponent(name).path) { return image }
      }
    }
    return UIImage(systemName: "person.crop.circle.fill")
  }

  private func applyColors() {
    backButton.backgroundColor = DoubaoStyle.toolbarButtonBackground(dark: dark)
    backButton.tintColor = DoubaoStyle.toolbarForeground(dark: dark)
    avatarView.backgroundColor = DoubaoStyle.toolbarButtonBackground(dark: dark)
    avatarView.tintColor = DoubaoStyle.toolbarForeground(dark: dark)
    titleLabel.textColor = DoubaoStyle.keyForeground(dark: dark)
  }

  @objc private func backTouchDown() { backButton.backgroundColor = DoubaoStyle.toolbarButtonPressedBackground(dark: dark) }
  @objc private func backTouchEnd() { backButton.backgroundColor = DoubaoStyle.toolbarButtonBackground(dark: dark) }

  @objc private func backTapped() {
    actionHandler.handle(.press, on: .character(""))
    if panel == .grid { onClose() } else { show(panel: .grid) }
  }

  @objc private func openApp() {
    actionHandler.handle(.release, on: .url(URL(string: "hamster://dev.fuxiao.app.hamster/main"), id: "openHamster"))
  }

  // MARK: - 磁贴页

  private func setupPages() {
    pagesView.isPagingEnabled = true
    pagesView.showsHorizontalScrollIndicator = false
    pagesView.delegate = self
    pagesView.backgroundColor = .clear
    addSubview(pagesView)
    for page in Tool.pages {
      for tool in page {
        let tile = TileControl(tool: tool)
        tile.addTarget(self, action: #selector(tileTapped(_:)), for: .touchUpInside)
        tile.addTarget(self, action: #selector(tileTouchDown(_:)), for: .touchDown)
        tile.addTarget(self, action: #selector(tileTouchEnd(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        pagesView.addSubview(tile)
        tileViews.append(tile)
      }
    }
    for _ in Tool.pages {
      let dot = UIView()
      dot.isUserInteractionEnabled = false
      addSubview(dot)
      dots.append(dot)
    }
    updateTileColors()
    updateDots()
  }

  private func updateTileColors() {
    for tile in tileViews {
      tile.backgroundColor = DoubaoLayerMetrics.tileBackground(dark: dark)
      tile.apply(iconColor: DoubaoLayerMetrics.tileIcon(dark: dark), labelColor: DoubaoLayerMetrics.tileLabel(dark: dark))
    }
  }

  private var currentPage: Int {
    guard pagesView.bounds.width > 0 else { return 0 }
    return Int((pagesView.contentOffset.x / pagesView.bounds.width).rounded())
  }

  private func updateDots() {
    for (index, dot) in dots.enumerated() {
      dot.backgroundColor = DoubaoLayerMetrics.pageDot(dark: dark, active: index == currentPage)
    }
  }

  func scrollToPage(_ page: Int) {
    pagesView.setContentOffset(CGPoint(x: CGFloat(page) * pagesView.bounds.width, y: 0), animated: false)
    updateDots()
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    if scrollView === pagesView { updateDots() }
  }

  @objc private func tileTouchDown(_ sender: TileControl) { sender.backgroundColor = DoubaoLayerMetrics.tilePressedBackground(dark: dark) }
  @objc private func tileTouchEnd(_ sender: TileControl) { sender.backgroundColor = DoubaoLayerMetrics.tileBackground(dark: dark) }

  @objc private func tileTapped(_ sender: TileControl) {
    actionHandler.handle(.press, on: .character(""))
    switch sender.tool {
    case .emoji: show(panel: .emoji)
    case .keyboardSelect: show(panel: .keyboardSelect)
    case .phrases: show(panel: .phrases)
    case .keyboardAdjust: show(panel: .keyboardAdjust)
    case .traditional:
      actionHandler.handle(.release, on: .shortCommand(.simplifiedTraditionalSwitch))
      showToast("已切换简繁")
    case .moreSettings:
      openApp()
    case .oneHanded, .customizeToolbar:
      showToast("暂不支持")
    default:
      showToast("离线版暂不支持")
    }
  }

  // MARK: - 子面板

  private func show(panel: Panel) {
    self.panel = panel
    subPanelView?.removeFromSuperview()
    subPanelView = nil
    let isGrid = panel == .grid
    pagesView.isHidden = !isGrid
    dots.forEach { $0.isHidden = !isGrid }
    titleLabel.isHidden = isGrid
    avatarView.isHidden = !isGrid
    switch panel {
    case .grid: break
    case .emoji:
      titleLabel.text = "表情"
      if emojiList.isEmpty {
        emojiList = EmojiCategory.allCases.filter { $0 != .frequent }.flatMap { category in category.emojis.map { emoji in emoji.char } }
      }
      subPanelView = emojiCollection
    case .keyboardSelect:
      titleLabel.text = "键盘选择"
      subPanelView = makeKeyboardSelectPanel()
    case .phrases:
      titleLabel.text = "常用语"
      subPanelView = makePhrasesPanel()
    case .keyboardAdjust:
      titleLabel.text = "键盘调节"
      subPanelView = makeAdjustPanel()
    }
    if let view = subPanelView { insertSubview(view, belowSubview: toastLabel) }
    setNeedsLayout()
  }

  // 键盘选择：拼音 9 键 / 拼音 26 键 / 英文 26 键 / 自定义键盘，与工具箱磁贴同样式，当前的描蓝边。
  private func makeKeyboardSelectPanel() -> UIView {
    let container = UIView()
    var options: [(String, KeyboardType, String?)] = [
      ("拼音9键", .chineseNineGrid, "chineseNineGrid"),
      ("拼音26键", .chinese(.lowercased), "chinese"),
      ("英文26键", .alphabetic(.lowercased), nil),
    ]
    for keyboard in keyboardContext.keyboards {
      options.append((keyboard.name, .custom(named: keyboard.name), "custom(\(keyboard.name))"))
    }
    let current = keyboardContext.selectKeyboard
    for (index, option) in options.enumerated() {
      let tile = OptionTile(title: option.0, index: index)
      let selected: Bool
      switch option.1 {
      case .chineseNineGrid: selected = current.isChineseNineGrid && !keyboardContext.keyboardType.isAlphabetic
      case .chinese: selected = current.isChinesePrimaryKeyboard && !keyboardContext.keyboardType.isAlphabetic
      case .alphabetic: selected = keyboardContext.keyboardType.isAlphabetic
      case .custom(let name, _):
        if case .custom(let currentName, _) = current { selected = name == currentName } else { selected = false }
      default: selected = false
      }
      tile.configure(dark: dark, selected: selected)
      tile.onTap = { [weak self] in self?.selectKeyboard(option.1, persistAs: option.2) }
      container.addSubview(tile)
    }
    return container
  }

  private func selectKeyboard(_ type: KeyboardType, persistAs value: String?) {
    if let value {
      DoubaoLocalSettings.setKeyboardType(value, base: keyboardContext.hamsterConfiguration?.keyboard?.useKeyboardType)
      keyboardContext.selectKeyboard = type
    }
    onClose()
    actionHandler.handle(.release, on: .keyboardType(type))
  }

  // 常用语：读主 App 写在组里的 custom_phrases.json（只读，不需要完全访问），点一条直接上屏。
  private func makePhrasesPanel() -> UIView {
    let scroll = UIScrollView()
    scroll.showsVerticalScrollIndicator = false
    let entries = (try? OfflineKeyboardSnapshotReader(fileURL: FileManager.customPhrasesJSONURL).read().entries) ?? []
    if entries.isEmpty {
      let label = UILabel()
      label.text = "还没有常用语，可在主 App「常用语」里添加"
      label.font = UIFont.systemFont(ofSize: 14)
      label.textColor = DoubaoLayerMetrics.tileLabel(dark: dark)
      label.textAlignment = .center
      label.tag = 9001
      scroll.addSubview(label)
    }
    for (index, entry) in entries.enumerated() {
      let row = OptionTile(title: entry.text, index: index)
      row.isRow = true
      row.configure(dark: dark, selected: false)
      row.onTap = { [weak self] in
        guard let self = self else { return }
        self.actionHandler.handle(.press, on: .character(""))
        self.keyboardContext.textDocumentProxy.insertText(entry.text)
        self.onClose()
      }
      scroll.addSubview(row)
    }
    return scroll
  }

  // 键盘调节：键盘高度滑杆（80%–130%，与主 App 设置同一项；存在键盘本机，主 App 之后再改以主 App 为准）。
  private func makeAdjustPanel() -> UIView {
    let container = UIView()
    let base = keyboardContext.hamsterConfiguration?.keyboard?.keyboardHeightScale ?? 1.0
    let value = Double(keyboardContext.keyboardHeightScale)
    let name = UILabel()
    name.text = "键盘高度"
    name.font = UIFont.systemFont(ofSize: 15)
    name.textColor = DoubaoStyle.keyForeground(dark: dark)
    name.tag = 1
    let valueLabel = UILabel()
    valueLabel.text = "\(Int((value * 100).rounded()))%"
    valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular)
    valueLabel.textColor = DoubaoLayerMetrics.tileLabel(dark: dark)
    valueLabel.textAlignment = .right
    valueLabel.tag = 2
    let slider = UISlider()
    slider.minimumValue = 0.8
    slider.maximumValue = 1.3
    slider.value = Float(value)
    slider.minimumTrackTintColor = DoubaoStyle.rgb(2, 144, 255)
    slider.maximumTrackTintColor = dark ? DoubaoStyle.rgb(53, 53, 53) : DoubaoStyle.rgb(210, 212, 216)
    slider.tag = 3
    slider.addAction(UIAction { _ in
      let stepped = (Double(slider.value) * 20).rounded() / 20
      valueLabel.text = "\(Int((stepped * 100).rounded()))%"
    }, for: .valueChanged)
    let commit: (Double) -> Void = { [weak self] newValue in
      guard let self = self else { return }
      DoubaoLocalSettings.setHeightScale(newValue, base: base)
      Self.reopenPanel = .keyboardAdjust
      NotificationCenter.default.post(name: .hamsterDoubaoRebuildKeyboard, object: nil)
      _ = self
    }
    slider.addAction(UIAction { _ in commit((Double(slider.value) * 20).rounded() / 20) }, for: [.touchUpInside, .touchUpOutside])
    let reset = UIButton(type: .system)
    reset.setTitle("恢复默认", for: .normal)
    reset.titleLabel?.font = UIFont.systemFont(ofSize: 14)
    reset.setTitleColor(DoubaoStyle.returnBlue, for: .normal)
    reset.tag = 4
    reset.addAction(UIAction { _ in commit(base) }, for: .touchUpInside)
    let hint = UILabel()
    hint.text = "主 App「布局与显示」里也能调；切到其他键盘层同样生效"
    hint.font = UIFont.systemFont(ofSize: 12)
    hint.textColor = DoubaoLayerMetrics.tileLabel(dark: dark)
    hint.tag = 5
    [name, valueLabel, slider, reset, hint].forEach { container.addSubview($0) }
    return container
  }

  // MARK: - 提示

  private func setupToast() {
    toastLabel.font = UIFont.systemFont(ofSize: 14)
    toastLabel.textAlignment = .center
    toastLabel.textColor = .white
    toastLabel.backgroundColor = UIColor.black.withAlphaComponent(0.75)
    toastLabel.layer.cornerRadius = 8
    toastLabel.clipsToBounds = true
    toastLabel.alpha = 0
    toastLabel.isUserInteractionEnabled = false
    addSubview(toastLabel)
  }

  func showToast(_ text: String) {
    toastSerial += 1
    let serial = toastSerial
    toastLabel.text = text
    setNeedsLayout()
    layoutIfNeeded()
    UIView.animate(withDuration: 0.15) { self.toastLabel.alpha = 1 }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
      guard let self = self, self.toastSerial == serial else { return }
      UIView.animate(withDuration: 0.25) { self.toastLabel.alpha = 0 }
    }
  }

  // MARK: - 布局

  override func layoutSubviews() {
    super.layoutSubviews()
    applyColors()
    let w = portraitWidth
    let d = DoubaoMetrics.toolbarButtonDiameter(width: w)
    let side = DoubaoMetrics.toolbarSideMargin(width: w)
    let isLandscape = keyboardContext.interfaceOrientation.isLandscape
    let centerY = toolbarHeight / 2 + (isLandscape ? 0 : DoubaoMetrics.toolbarButtonDownShift)
    backButton.frame = CGRect(x: side, y: centerY - d / 2, width: d, height: d)
    backButton.layer.cornerRadius = d / 2
    avatarView.frame = CGRect(x: bounds.width - side - d, y: centerY - d / 2, width: d, height: d)
    avatarView.layer.cornerRadius = d / 2
    titleLabel.frame = CGRect(x: side + d + 8, y: centerY - 12, width: bounds.width - 2 * (side + d + 8), height: 24)

    let areaTop = toolbarHeight
    let area = CGRect(x: 0, y: areaTop, width: bounds.width, height: max(0, bounds.height - areaTop))

    // 磁贴页
    pagesView.frame = area
    let pageCount = Tool.pages.count
    pagesView.contentSize = CGSize(width: area.width * CGFloat(pageCount), height: area.height)
    let tile = DoubaoLayerMetrics.tileSize * k
    for (index, view) in tileViews.enumerated() {
      let page = index / 8, slot = index % 8, row = slot / 4, col = slot % 4
      let x = CGFloat(page) * area.width + contentOffsetX + (DoubaoLayerMetrics.tileLeading + CGFloat(col) * DoubaoLayerMetrics.tilePitchX) * k
      let y = DoubaoLayerMetrics.tileFirstRowTop * vs + CGFloat(row) * DoubaoLayerMetrics.tilePitchY * vs
      view.frame = CGRect(x: x, y: y, width: tile, height: tile)
      view.layer.cornerRadius = DoubaoLayerMetrics.tileCornerRadius * k
      view.layoutTile(scale: k)
    }
    let dotD = DoubaoLayerMetrics.pageDotDiameter
    let dotsWidth = DoubaoLayerMetrics.pageDotSpacing * CGFloat(pageCount - 1)
    for (index, dot) in dots.enumerated() {
      let cx = bounds.width / 2 - dotsWidth / 2 + CGFloat(index) * DoubaoLayerMetrics.pageDotSpacing
      let cy = areaTop + DoubaoLayerMetrics.pageDotCenterY * vs
      dot.frame = CGRect(x: cx - dotD / 2, y: cy - dotD / 2, width: dotD, height: dotD)
      dot.layer.cornerRadius = dotD / 2
    }
    updateDots()

    // 子面板
    if let sub = subPanelView {
      sub.frame = area
      layoutSubPanel(sub, in: CGRect(origin: .zero, size: area.size))
    }

    let toastSize = toastLabel.sizeThatFits(CGSize(width: bounds.width - 40, height: 40))
    toastLabel.frame = CGRect(x: (bounds.width - toastSize.width) / 2, y: areaTop + area.height / 2 - toastSize.height / 2, width: toastSize.width, height: toastSize.height)
  }

  private func layoutSubPanel(_ sub: UIView, in rect: CGRect) {
    let margin = DoubaoLayerMetrics.tileLeading * k
    switch panel {
    case .emoji:
      emojiCollection.contentInset = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
      emojiCollection.collectionViewLayout.invalidateLayout()
    case .keyboardSelect:
      let tile = DoubaoLayerMetrics.tileSize * k
      for case let option as OptionTile in sub.subviews {
        let row = option.index / 4, col = option.index % 4
        option.frame = CGRect(x: contentOffsetX + margin + CGFloat(col) * DoubaoLayerMetrics.tilePitchX * k,
                              y: DoubaoLayerMetrics.tileFirstRowTop * vs + CGFloat(row) * DoubaoLayerMetrics.tilePitchY * vs,
                              width: tile, height: tile)
        option.layer.cornerRadius = DoubaoLayerMetrics.tileCornerRadius * k
      }
    case .phrases:
      guard let scroll = sub as? UIScrollView else { return }
      let rowHeight: CGFloat = 44
      var y: CGFloat = 8
      for view in scroll.subviews {
        if let option = view as? OptionTile {
          option.frame = CGRect(x: 12, y: y, width: rect.width - 24, height: rowHeight)
          option.layer.cornerRadius = 10
          y += rowHeight + 8
        } else if view.tag == 9001 {
          view.frame = CGRect(x: 12, y: rect.height / 2 - 20, width: rect.width - 24, height: 40)
        }
      }
      scroll.contentSize = CGSize(width: rect.width, height: y)
    case .keyboardAdjust:
      let left = contentOffsetX + margin
      let width = 440 * k - 2 * margin
      for view in sub.subviews {
        switch view.tag {
        case 1: view.frame = CGRect(x: left, y: 24 * vs, width: width / 2, height: 22)
        case 2: view.frame = CGRect(x: left + width / 2, y: 24 * vs, width: width / 2, height: 22)
        case 3: view.frame = CGRect(x: left, y: 60 * vs, width: width, height: 32)
        case 4: view.frame = CGRect(x: left + width - 90, y: 110 * vs, width: 90, height: 30)
        case 5: view.frame = CGRect(x: left, y: 110 * vs, width: width - 96, height: 30)
        default: break
        }
      }
    case .grid: break
    }
  }

  // MARK: - 表情网格

  func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { emojiList.count }

  func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "e", for: indexPath) as! EmojiCell
    cell.label.text = emojiList[indexPath.item]
    return cell
  }

  func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
    let width = (collectionView.bounds.width - 16) / 8
    return CGSize(width: floor(width), height: 44)
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    actionHandler.handle(.press, on: .character(""))
    keyboardContext.textDocumentProxy.insertText(emojiList[indexPath.item])
  }
}

// MARK: - 子视图

private final class TileControl: UIControl {
  let tool: DoubaoToolboxView.Tool
  private let iconView = UIImageView()
  private let glyphLabel = UILabel()
  private let label = UILabel()

  init(tool: DoubaoToolboxView.Tool) {
    self.tool = tool
    super.init(frame: .zero)
    accessibilityLabel = tool.title
    iconView.contentMode = .center
    iconView.isUserInteractionEnabled = false
    glyphLabel.isUserInteractionEnabled = false
    glyphLabel.textAlignment = .center
    label.isUserInteractionEnabled = false
    label.textAlignment = .center
    label.text = tool.title
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.8
    addSubview(iconView)
    addSubview(glyphLabel)
    addSubview(label)
    if tool == .traditional { glyphLabel.text = "繁" }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(iconColor: UIColor, labelColor: UIColor) {
    iconView.tintColor = iconColor
    glyphLabel.textColor = iconColor
    label.textColor = labelColor
  }

  func layoutTile(scale k: CGFloat) {
    let iconBox = DoubaoLayerMetrics.tileIconSize * k
    let config = UIImage.SymbolConfiguration(pointSize: iconBox * 0.9, weight: .regular)
    if iconView.image == nil {
      if tool == .moreSettings {
        iconView.image = Self.hexagonSettingsImage(size: iconBox)
      } else if tool == .emoji {
        iconView.image = Self.smileyImage(size: iconBox)
      }
      for name in tool.symbolNames where iconView.image == nil {
        if let image = UIImage(systemName: name, withConfiguration: config) { iconView.image = image; break }
      }
      iconView.transform = CGAffineTransform(rotationAngle: tool.symbolRotation)
    }
    iconView.bounds = CGRect(x: 0, y: 0, width: iconBox * 1.4, height: iconBox * 1.4)
    iconView.center = CGPoint(x: bounds.width / 2, y: DoubaoLayerMetrics.tileIconCenterY * k)
    let iconFrame = CGRect(x: (bounds.width - iconBox * 1.4) / 2, y: DoubaoLayerMetrics.tileIconCenterY * k - iconBox * 0.7, width: iconBox * 1.4, height: iconBox * 1.4)
    glyphLabel.font = UIFont.systemFont(ofSize: iconBox * 1.15, weight: .medium)
    glyphLabel.frame = iconFrame
    label.font = UIFont.systemFont(ofSize: DoubaoLayerMetrics.tileLabelFontSize * k)
    label.frame = CGRect(x: 2, y: DoubaoLayerMetrics.tileLabelCenterY * k - 9 * k, width: bounds.width - 4, height: 18 * k)
  }

  /// 「表情」：线框笑脸（系统 smiley 在 iOS 26 上是实心的，与 IMG_1425 不像，改为代码绘制）。
  static func smileyImage(size: CGFloat) -> UIImage {
    let s = size
    return UIGraphicsImageRenderer(size: CGSize(width: s, height: s)).image { _ in
      let c = CGPoint(x: s / 2, y: s / 2), line = max(1.2, s * 0.075)
      UIColor.black.setStroke()
      UIColor.black.setFill()
      let face = UIBezierPath(arcCenter: c, radius: s * 0.46, startAngle: 0, endAngle: .pi * 2, clockwise: true)
      face.lineWidth = line
      face.stroke()
      for dx in [-0.16, 0.16] {
        UIBezierPath(arcCenter: CGPoint(x: c.x + s * CGFloat(dx), y: c.y - s * 0.1), radius: s * 0.055, startAngle: 0, endAngle: .pi * 2, clockwise: true).fill()
      }
      let smile = UIBezierPath(arcCenter: CGPoint(x: c.x, y: c.y - s * 0.02), radius: s * 0.24, startAngle: .pi * 0.15, endAngle: .pi * 0.85, clockwise: true)
      smile.lineWidth = line
      smile.lineCapStyle = .round
      smile.stroke()
    }.withRenderingMode(.alwaysTemplate)
  }

  /// 「更多设置」：圆角六边形 + 中间小圆（代码绘制，形似 IMG_1426）。
  static func hexagonSettingsImage(size: CGFloat) -> UIImage {
    let s = size
    return UIGraphicsImageRenderer(size: CGSize(width: s, height: s)).image { _ in
      let c = CGPoint(x: s / 2, y: s / 2), r = s * 0.48
      let path = UIBezierPath()
      for i in 0..<6 {
        let a = CGFloat(i) * .pi / 3 - .pi / 2
        let p = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
      }
      path.close()
      path.lineWidth = max(1.2, s * 0.075)
      path.lineJoinStyle = .round
      UIColor.black.setStroke()
      path.stroke()
      let inner = UIBezierPath(arcCenter: c, radius: s * 0.17, startAngle: 0, endAngle: .pi * 2, clockwise: true)
      inner.lineWidth = path.lineWidth
      inner.stroke()
    }.withRenderingMode(.alwaysTemplate)
  }
}

/// 子面板里的选项（键盘选择磁贴 / 常用语行）。
private final class OptionTile: UIControl {
  let index: Int
  var isRow = false
  var onTap: (() -> Void)?
  private let label = UILabel()
  private var dark = true

  init(title: String, index: Int) {
    self.index = index
    super.init(frame: .zero)
    label.text = title
    label.textAlignment = .center
    label.numberOfLines = 2
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.7
    label.isUserInteractionEnabled = false
    addSubview(label)
    addTarget(self, action: #selector(tapped), for: .touchUpInside)
    addTarget(self, action: #selector(down), for: .touchDown)
    addTarget(self, action: #selector(up), for: [.touchUpInside, .touchUpOutside, .touchCancel])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(dark: Bool, selected: Bool) {
    self.dark = dark
    backgroundColor = DoubaoLayerMetrics.tileBackground(dark: dark)
    label.textColor = selected ? DoubaoStyle.returnBlue : DoubaoStyle.keyForeground(dark: dark)
    label.font = UIFont.systemFont(ofSize: 14, weight: selected ? .medium : .regular)
    layer.borderWidth = selected ? 1.5 : 0
    layer.borderColor = DoubaoStyle.returnBlue.cgColor
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    label.textAlignment = isRow ? .left : .center
    label.numberOfLines = isRow ? 1 : 2
    label.frame = bounds.insetBy(dx: isRow ? 14 : 4, dy: 4)
  }

  @objc private func tapped() { onTap?() }
  @objc private func down() { backgroundColor = DoubaoLayerMetrics.tilePressedBackground(dark: dark) }
  @objc private func up() { backgroundColor = DoubaoLayerMetrics.tileBackground(dark: dark) }
}

private final class EmojiCell: UICollectionViewCell {
  let label = UILabel()
  override init(frame: CGRect) {
    super.init(frame: frame)
    label.font = UIFont.systemFont(ofSize: 28)
    label.textAlignment = .center
    contentView.addSubview(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layoutSubviews() {
    super.layoutSubviews()
    label.frame = contentView.bounds
  }
}

private final class PaddingLabel: UILabel {
  override func sizeThatFits(_ size: CGSize) -> CGSize {
    let s = super.sizeThatFits(size)
    return CGSize(width: s.width + 28, height: s.height + 14)
  }
}
