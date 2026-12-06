//
//  DoubaoSymbolKeyboard.swift
//
//  豆包风格符号页（按伊森同机真机 IMG_1424 照着排；豆包风格开着时代替分类符号键盘）：
//  · 前两行：当前分类的符号，每行 10 键，与 26 键字母键同位、同宽、同色；左右滑动翻页。
//  · 第三行：「123」| 。，、？！. | ⌫（「123」「⌫」与 ⇧ / ⌫ 同宽，功能键色）。
//  · 第四行：蓝色「←」返回键 + 可横向滑动的分类条：最近（时钟，选中时垫圆底）、中、英、括号、货币、数学、序号、圆圈、上下标、拼音、あ、な、…
//  顶部工具栏位置的快捷符号条见 DoubaoQuickSymbolBar。行高、内边距用 26 键同一套（随键盘高度滑杆缩放）。
//

import UIKit

final class DoubaoSymbolKeyboard: UIView, UIScrollViewDelegate {
  struct Category {
    let id: String
    /// 分类条上的文字：一行（「中」）或上下两行（「{ }」/「《》」）；nil 表示画时钟图标（最近）。
    let label: [String]?
    let symbols: () -> [String]
  }

  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private var dark: Bool { keyboardContext.hasDarkColorScheme }

  private let pagesView = UIScrollView()
  private var symbolKeys: [SymbolKey] = []
  private var row3Keys: [SymbolKey] = []
  private let numberKey = SymbolKey(title: "123", isFunction: true)
  private let deleteKey = SymbolKey(title: "", isFunction: true)
  private let returnKey = UIButton(type: .custom)
  private let categoryScroll = UIScrollView()
  private var categoryViews: [CategoryItem] = []
  private var selectedCategory = 0
  private var deleteTimer: Timer?

  static let categories: [Category] = {
    func chars(_ s: String) -> [String] { s.map { String($0) } }
    return [
      Category(id: "recent", label: nil, symbols: { DoubaoLocalSettings.recentSymbols }),
      Category(id: "cn", label: ["中"], symbols: { SymbolCategory.cn.symbolsString.map { $0.trimmingCharacters(in: .whitespaces) } }),
      Category(id: "en", label: ["英"], symbols: { SymbolCategory.ascii.symbolsString }),
      Category(id: "bracket", label: ["{ }", "《》"], symbols: { chars("()[]{}<>（）［］｛｝《》〈〉「」『』【】〔〕〖〗«»‹›⟨⟩") }),
      Category(id: "currency", label: ["$¥", "£€"], symbols: { chars("$¥£€￥¢₩₽₹฿₫₱₦₴₺₪₡₲₵₸₮") }),
      Category(id: "math", label: ["+=", "×÷"], symbols: { SymbolCategory.math.symbolsString }),
      Category(id: "ordinal", label: ["一二", "三四"], symbols: { chars("一二三四五六七八九十百千万亿零壹贰叁肆伍陆柒捌玖拾佰仟ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅪⅫⅰⅱⅲⅳⅴⅵⅶⅷⅸⅹ") }),
      Category(id: "circled", label: ["①②", "③④"], symbols: { chars("①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳⑴⑵⑶⑷⑸⑹⑺⑻⑼⑽⒈⒉⒊⒋⒌⒍⒎⒏⒐⒑㊀㊁㊂㊃㊄㊅㊆㊇㊈㊉") }),
      Category(id: "script", label: ["1 2", "3 4"], symbols: { chars("¹²³⁴⁵⁶⁷⁸⁹⁰⁺⁻⁼⁽⁾ⁿ₁₂₃₄₅₆₇₈₉₀₊₋₌₍₎½⅓⅔¼¾⅛⅜⅝⅞‰") }),
      Category(id: "pinyin", label: ["ǎ"], symbols: { SymbolCategory.pinyin.symbolsString }),
      Category(id: "hiragana", label: ["あ"], symbols: { chars("あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをんがぎぐげござじずぜぞだぢづでどばびぶべぼぱぴぷぺぽぁぃぅぇぉっゃゅょゎ") }),
      Category(id: "katakana", label: ["な"], symbols: { chars("アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲンガギグゲゴザジズゼゾダヂヅデドバビブベボパピプペポァィゥェォッャュョヮヴー") }),
      Category(id: "greek", label: ["α"], symbols: { SymbolCategory.grease.symbolsString }),
      Category(id: "russian", label: ["я"], symbols: { SymbolCategory.rusa.symbolsString }),
      Category(id: "bopomofo", label: ["ㄅ"], symbols: { SymbolCategory.bopomofo.symbolsString }),
      Category(id: "radical", label: ["⺮"], symbols: { SymbolCategory.radical.symbolsString }),
      Category(id: "korean", label: ["한"], symbols: { SymbolCategory.korea.symbolsString }),
      Category(id: "phonetic", label: ["ə"], symbols: { SymbolCategory.phonetic.symbolsString }),
      Category(id: "latin", label: ["é"], symbols: { SymbolCategory.lation.symbolsString }),
      Category(id: "unit", label: ["℃"], symbols: { SymbolCategory.unit.symbolsString }),
      Category(id: "special", label: ["※"], symbols: { SymbolCategory.special.symbolsString }),
    ]
  }()

  init(keyboardContext: KeyboardContext, actionHandler: KeyboardActionHandler) {
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    super.init(frame: .zero)
    backgroundColor = .clear

    pagesView.isPagingEnabled = true
    pagesView.showsHorizontalScrollIndicator = false
    pagesView.delegate = self
    addSubview(pagesView)

    for title in DoubaoLayerMetrics.symbolRow3Keys {
      let key = SymbolKey(title: title, isFunction: false)
      key.addTarget(self, action: #selector(symbolTapped(_:)), for: .touchUpInside)
      addSubview(key)
      row3Keys.append(key)
    }
    numberKey.titleFontSize = 17
    numberKey.addTarget(self, action: #selector(numberTapped), for: .touchUpInside)
    addSubview(numberKey)
    deleteKey.icon = DoubaoGlyphs.cachedDeleteImage
    deleteKey.addTarget(self, action: #selector(deleteDown), for: .touchDown)
    deleteKey.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    addSubview(deleteKey)

    returnKey.setImage(DoubaoGlyphs.arrowLeftImage(), for: .normal)
    returnKey.tintColor = .white
    returnKey.backgroundColor = DoubaoStyle.returnBlue
    returnKey.accessibilityLabel = "返回"
    returnKey.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)
    addSubview(returnKey)

    categoryScroll.showsHorizontalScrollIndicator = false
    addSubview(categoryScroll)
    for (index, category) in Self.categories.enumerated() {
      let item = CategoryItem(category: category, index: index)
      item.addTarget(self, action: #selector(categoryTapped(_:)), for: .touchUpInside)
      categoryScroll.addSubview(item)
      categoryViews.append(item)
    }
    reloadSymbols()

    // 键盘高度由各层自己撑起：四行 × 行高（与 26 键同高，随键盘高度滑杆缩放）。
    let height = heightAnchor.constraint(equalToConstant: KeyboardLayoutConfiguration.standard(for: keyboardContext).rowHeight * 4)
    height.priority = .defaultHigh
    height.isActive = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  // MARK: - 数据

  private func reloadSymbols() {
    symbolKeys.forEach { $0.removeFromSuperview() }
    symbolKeys = Self.categories[selectedCategory].symbols().filter { !$0.isEmpty }.map {
      let key = SymbolKey(title: $0, isFunction: false)
      key.addTarget(self, action: #selector(symbolTapped(_:)), for: .touchUpInside)
      pagesView.addSubview(key)
      return key
    }
    pagesView.contentOffset = .zero
    applyColors()
    setNeedsLayout()
  }

  private func applyColors() {
    let d = dark
    (symbolKeys + row3Keys + [numberKey, deleteKey]).forEach { $0.apply(dark: d) }
    for item in categoryViews { item.apply(dark: d, selected: item.index == selectedCategory) }
  }

  // MARK: - 布局

  override func layoutSubviews() {
    super.layoutSubviews()
    applyColors()
    let config = KeyboardLayoutConfiguration.standard(for: keyboardContext)
    let rowHeight = config.rowHeight
    let insets = config.buttonInsets
    let w = bounds.width
    let k = keyboardContext.doubaoPortraitWidth / 440
    let vs = DoubaoLayerMetrics.verticalScale(rowHeight: rowHeight, portraitWidth: keyboardContext.doubaoPortraitWidth)
    let radius = config.buttonCornerRadius
    let cellWidth = w / 10

    // 前两行：每页 20 个
    pagesView.frame = CGRect(x: 0, y: 0, width: w, height: rowHeight * 2)
    let pageCount = max(1, Int(ceil(Double(symbolKeys.count) / 20)))
    pagesView.contentSize = CGSize(width: w * CGFloat(pageCount), height: rowHeight * 2)
    for (index, key) in symbolKeys.enumerated() {
      let page = index / 20, slot = index % 20, row = slot / 10, col = slot % 10
      let cell = CGRect(x: CGFloat(page) * w + CGFloat(col) * cellWidth, y: CGFloat(row) * rowHeight, width: cellWidth, height: rowHeight)
      key.frame = cell.inset(by: insets)
      key.cornerRadius = radius
    }

    // 第三行
    let row3Y = rowHeight * 2
    let sideCell = w * 0.1297
    numberKey.frame = CGRect(x: 0, y: row3Y, width: sideCell, height: rowHeight).inset(by: insets)
    numberKey.cornerRadius = radius
    deleteKey.frame = CGRect(x: w - sideCell, y: row3Y, width: sideCell, height: rowHeight).inset(by: insets)
    deleteKey.cornerRadius = radius
    let row3KeyFrameY = row3Y + insets.top, row3KeyHeight = rowHeight - insets.top - insets.bottom
    let leftOffset = max(0, (w - 440 * k) / 2)
    for (index, key) in row3Keys.enumerated() {
      let x = leftOffset + (DoubaoLayerMetrics.symbolRow3FirstKeyX + CGFloat(index) * DoubaoLayerMetrics.symbolRow3KeyPitch) * k
      key.frame = CGRect(x: x, y: row3KeyFrameY, width: DoubaoLayerMetrics.symbolRow3KeyWidth * k, height: row3KeyHeight)
      key.cornerRadius = radius
    }

    // 第四行分类条
    let stripCenterY = DoubaoLayerMetrics.categoryCenterYInKeysArea * vs
    let returnHeight = DoubaoLayerMetrics.categoryReturnHeight * vs
    returnKey.frame = CGRect(x: insets.left, y: stripCenterY - returnHeight / 2, width: sideCell - insets.left - insets.right, height: returnHeight)
    returnKey.layer.cornerRadius = radius
    let stripLeft = returnKey.frame.maxX + 4 * k
    categoryScroll.frame = CGRect(x: stripLeft, y: stripCenterY - 22 * vs, width: w - stripLeft, height: 44 * vs)
    var maxX: CGFloat = 0
    for (index, item) in categoryViews.enumerated() {
      let centerX: CGFloat
      if index == 0 {
        centerX = DoubaoLayerMetrics.categoryRecentCenterX * k
      } else {
        centerX = (DoubaoLayerMetrics.categoryFirstTextCenterX + CGFloat(index - 1) * DoubaoLayerMetrics.categoryPitch) * k
      }
      let d = DoubaoLayerMetrics.categoryRecentDiameter * k
      item.frame = CGRect(x: centerX - stripLeft - d / 2, y: categoryScroll.bounds.height / 2 - d / 2, width: d, height: d)
      item.layoutItem(scale: k)
      maxX = item.frame.maxX
    }
    categoryScroll.contentSize = CGSize(width: maxX + 8, height: categoryScroll.bounds.height)
  }

  // MARK: - 操作

  @objc private func symbolTapped(_ sender: SymbolKey) {
    actionHandler.handle(.press, on: .character(""))
    keyboardContext.textDocumentProxy.insertText(sender.title)
    DoubaoLocalSettings.noteSymbolUsed(sender.title)
  }

  @objc private func numberTapped() {
    actionHandler.handle(.press, on: .character(""))
    actionHandler.handle(.release, on: .keyboardType(.numericNineGrid))
  }

  @objc private func returnTapped() {
    actionHandler.handle(.press, on: .character(""))
    actionHandler.handle(.release, on: .returnLastKeyboard)
  }

  @objc private func categoryTapped(_ sender: CategoryItem) {
    actionHandler.handle(.press, on: .character(""))
    selectedCategory = sender.index
    reloadSymbols()
  }

  @objc private func deleteDown() {
    actionHandler.handle(.press, on: .backspace)
    actionHandler.handle(.release, on: .backspace)
    deleteTimer?.invalidate()
    deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
      self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
        self?.actionHandler.handle(.repeatPress, on: .backspace)
      }
    }
  }

  @objc private func deleteUp() {
    deleteTimer?.invalidate()
    deleteTimer = nil
  }
}

// MARK: - 按键

final class SymbolKey: UIControl {
  let title: String
  let isFunction: Bool
  var icon: UIImage? { didSet { iconView.image = icon } }
  var titleFontSize: CGFloat = DoubaoLayerMetrics.symbolKeyFontSize
  var cornerRadius: CGFloat = 8.5 { didSet { layer.cornerRadius = cornerRadius } }
  private let label = UILabel()
  private let iconView = UIImageView()
  private var dark = true

  init(title: String, isFunction: Bool) {
    self.title = title
    self.isFunction = isFunction
    super.init(frame: .zero)
    label.text = title
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.5
    label.isUserInteractionEnabled = false
    iconView.contentMode = .center
    iconView.isUserInteractionEnabled = false
    addSubview(label)
    addSubview(iconView)
    layer.shadowOffset = CGSize(width: 0, height: DoubaoStyle.keyShadowOffset)
    layer.shadowRadius = 0
    layer.shadowOpacity = 1
    accessibilityLabel = title
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isHighlighted: Bool { didSet { updateBackground() } }

  func apply(dark: Bool) {
    self.dark = dark
    label.textColor = DoubaoStyle.keyForeground(dark: dark)
    iconView.tintColor = DoubaoStyle.keyForeground(dark: dark)
    layer.shadowColor = DoubaoStyle.keyShadow(dark: dark).cgColor
    updateBackground()
  }

  private func updateBackground() {
    if isFunction {
      backgroundColor = dark ? (isHighlighted ? DoubaoStyle.darkFunctionKeyPressed : DoubaoStyle.darkFunctionKey)
        : (isHighlighted ? DoubaoStyle.lightFunctionKeyPressed : DoubaoStyle.lightFunctionKey)
    } else {
      backgroundColor = dark ? (isHighlighted ? DoubaoStyle.darkKeyPressed : DoubaoStyle.darkKey)
        : (isHighlighted ? DoubaoStyle.lightKeyPressed : DoubaoStyle.lightKey)
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    label.font = DoubaoLayerMetrics.symbolFont(for: title, size: titleFontSize)
    label.frame = bounds.insetBy(dx: 2, dy: 0).offsetBy(dx: DoubaoLayerMetrics.inkCenteringOffset(for: title, size: titleFontSize), dy: 0)
    iconView.frame = bounds
    layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
  }
}

private final class CategoryItem: UIControl {
  let index: Int
  private let category: DoubaoSymbolKeyboard.Category
  private let line1 = UILabel()
  private let line2 = UILabel()
  private let iconView = UIImageView()

  init(category: DoubaoSymbolKeyboard.Category, index: Int) {
    self.category = category
    self.index = index
    super.init(frame: .zero)
    [line1, line2].forEach {
      $0.textAlignment = .center
      $0.isUserInteractionEnabled = false
      addSubview($0)
    }
    iconView.contentMode = .center
    iconView.isUserInteractionEnabled = false
    addSubview(iconView)
    if let label = category.label {
      line1.text = label.first
      line2.text = label.count > 1 ? label[1] : nil
    } else {
      iconView.image = UIImage(systemName: "clock", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .regular))
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(dark: Bool, selected: Bool) {
    let color = selected ? DoubaoStyle.keyForeground(dark: dark) : DoubaoLayerMetrics.categoryText(dark: dark)
    line1.textColor = color
    line2.textColor = color
    iconView.tintColor = color
    backgroundColor = selected ? DoubaoLayerMetrics.categorySelectedBackground(dark: dark) : .clear
  }

  func layoutItem(scale k: CGFloat) {
    layer.cornerRadius = bounds.width / 2
    iconView.frame = bounds
    if line2.text == nil {
      line1.font = UIFont.systemFont(ofSize: 15 * k)
      line1.frame = bounds
      line2.frame = .zero
    } else {
      line1.font = UIFont.systemFont(ofSize: 9 * k, weight: .medium)
      line2.font = UIFont.systemFont(ofSize: 9 * k, weight: .medium)
      let h = 10 * k
      line1.frame = CGRect(x: 0, y: bounds.midY - h, width: bounds.width, height: h)
      line2.frame = CGRect(x: 0, y: bounds.midY, width: bounds.width, height: h)
    }
  }
}
