//
//  DoubaoQuickSymbolBar.swift
//
//  豆包风格 123 数字层 / 符号页顶部（工具栏位置）的快捷符号条：
//  左边一排可横向滑动的常用符号（IMG_1424 / IMG_1427：，？@ . / ： ～ - 。！…），细竖线，右端「×」回到上一个键盘。
//  几何与候选栏同一基准（见 DoubaoLayerMetrics），符号字号同候选字 20pt。
//

import UIKit

final class DoubaoQuickSymbolBar: UIView {
  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let scrollView = UIScrollView()
  private var buttons: [UIButton] = []
  private let separator = UIView()
  private let closeButton = UIButton(type: .custom)

  init(keyboardContext: KeyboardContext, actionHandler: KeyboardActionHandler) {
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    super.init(frame: .zero)
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.alwaysBounceHorizontal = true
    addSubview(scrollView)
    for symbol in DoubaoLayerMetrics.quickSymbols {
      let button = UIButton(type: .custom)
      button.setTitle(symbol, for: .normal)
      button.titleLabel?.font = DoubaoLayerMetrics.symbolFont(for: symbol, size: DoubaoLayerMetrics.quickSymbolFontSize)
      button.addTarget(self, action: #selector(symbolTapped(_:)), for: .touchUpInside)
      scrollView.addSubview(button)
      buttons.append(button)
    }
    addSubview(separator)
    closeButton.setImage(DoubaoGlyphs.closeImage(), for: .normal)
    closeButton.accessibilityLabel = "关闭"
    closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    addSubview(closeButton)
    applyColors()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func applyColors() {
    let dark = keyboardContext.hasDarkColorScheme
    let text = DoubaoStyle.candidateText(dark: dark)
    buttons.forEach {
      $0.setTitleColor(text, for: .normal)
      $0.setTitleColor(text.withAlphaComponent(0.4), for: .highlighted)
    }
    separator.backgroundColor = DoubaoStyle.candidateSeparator(dark: dark)
    closeButton.tintColor = DoubaoStyle.candidateChevron(dark: dark)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    applyColors()
    let k = keyboardContext.doubaoPortraitWidth / 440
    let vs = DoubaoCandidateMetrics.verticalScale(toolbarHeight: bounds.height, portraitWidth: keyboardContext.doubaoPortraitWidth) / k
    let separatorX = bounds.width - DoubaoLayerMetrics.quickSeparatorTrailing * k
    let centerY = DoubaoLayerMetrics.quickSymbolCenterY * vs * k
    scrollView.frame = CGRect(x: 0, y: 0, width: max(0, separatorX - 0.5), height: bounds.height)
    let cell = DoubaoLayerMetrics.quickSymbolCellWidth * k
    for (index, button) in buttons.enumerated() {
      let shift = DoubaoLayerMetrics.inkCenteringOffset(for: button.title(for: .normal) ?? "", size: DoubaoLayerMetrics.quickSymbolFontSize)
      button.frame = CGRect(x: CGFloat(index) * cell + shift, y: centerY - 20, width: cell, height: 40)
    }
    scrollView.contentSize = CGSize(width: CGFloat(buttons.count) * cell, height: bounds.height)
    let sepHeight = DoubaoCandidateMetrics.separatorHeight * vs * k
    separator.frame = CGRect(x: separatorX - 0.5, y: DoubaoCandidateMetrics.separatorCenterY * vs * k - sepHeight / 2, width: 1, height: sepHeight)
    let closeCenterX = bounds.width - DoubaoLayerMetrics.quickCloseTrailing * k
    let closeCenterY = DoubaoLayerMetrics.quickCloseCenterY * vs * k
    closeButton.frame = CGRect(x: closeCenterX - 20, y: closeCenterY - 20, width: 40, height: 40)
  }

  @objc private func symbolTapped(_ sender: UIButton) {
    guard let symbol = sender.title(for: .normal) else { return }
    actionHandler.handle(.press, on: .character(""))
    keyboardContext.textDocumentProxy.insertText(symbol)
    DoubaoLocalSettings.noteSymbolUsed(symbol)
  }

  @objc private func closeTapped() {
    actionHandler.handle(.press, on: .character(""))
    actionHandler.handle(.release, on: .returnLastKeyboard)
  }
}
