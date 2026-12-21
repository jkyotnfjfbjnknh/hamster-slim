//
//  CandidateWordsCollectionView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import OSLog
import UIKit

/**
 候选文字集合视图
 */
public class CandidateWordsCollectionView: UICollectionView {
  var style: CandidateBarStyle

  /// RIME 上下文
  let rimeContext: RimeContext

  let keyboardContext: KeyboardContext

  let actionHandler: KeyboardActionHandler

  /// 水平滚动方向布局
  let horizontalLayout: UICollectionViewLayout

  /// 垂直滚动方向布局
  let verticalLayout: UICollectionViewLayout

  /// Combine
  var subscriptions = Set<AnyCancellable>()

  /// 候选栏状态
  var candidatesViewState: CandidateBarView.State

  /// 当前用户输入，用来判断滚动候选栏是否滚动到首个首选字
  var currentUserInputKey: String = ""

  /// 3.2.18: 字母布局下 Rime 不喂字，候选栏改由英文联想 store 供数；
  /// 其余布局与既往一致，只读 rimeContext 的候选。
  var usesEnglishSuggestions: Bool { keyboardContext.keyboardType.isAlphabetic }

  var displayedSuggestions: [CandidateSuggestion] {
    let normal = usesEnglishSuggestions ? keyboardContext.englishSuggestionStore.candidates : rimeContext.suggestions
    guard let hint = pasteboardHintCandidate else { return normal }
    return [hint] + normal
  }

  /// 3.2.37: 粘贴板提示项（仅非豆包分支展示，豆包分支不受影响）。
  var pasteboardHintCandidate: CandidateSuggestion? {
    guard !keyboardContext.isDoubaoStyleEnabled else { return nil }
    return keyboardContext.pasteboardHintStore.hintCandidate
  }

  init(
    style: CandidateBarStyle,
    keyboardContext: KeyboardContext,
    actionHandler: KeyboardActionHandler,
    rimeContext: RimeContext
  ) {
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    self.rimeContext = rimeContext
    self.candidatesViewState = keyboardContext.candidatesViewState

    self.horizontalLayout = {
      let layout = AlignedCollectionViewFlowLayout(horizontalAlignment: .justified, verticalAlignment: .center)
      layout.scrollDirection = .horizontal
      return layout
    }()

    self.verticalLayout = {
      let layout = SeparatorCollectionViewFlowLayout()
      layout.scrollDirection = .vertical
      return layout
    }()

    super.init(frame: .zero, collectionViewLayout: horizontalLayout)

    self.delegate = self
    self.dataSource = self
    self.register(CandidateWordCell.self, forCellWithReuseIdentifier: CandidateWordCell.identifier)

    self.backgroundColor = UIColor.clear

    // 3.2.27: iOS 26+ scroll edge effect 会在矮候选行上下叠出整行模糊
    // （xtool 以 iOS 27.1 SDK 链接后 automatic 样式生效），候选文字须完全清晰，四边全关。
    if #available(iOS 26.0, *) {
      topEdgeEffect.isHidden = true
      bottomEdgeEffect.isHidden = true
      leftEdgeEffect.isHidden = true
      rightEdgeEffect.isHidden = true
    }
    // 水平划动状态下不允许垂直划动
    self.showsHorizontalScrollIndicator = false
    self.alwaysBounceHorizontal = true
    self.alwaysBounceVertical = false

    let gesture = UISwipeGestureRecognizer(target: self, action: #selector(downSwipeGesture(_:)))
    gesture.direction = .down
    self.addGestureRecognizer(gesture)

    combine()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @objc func downSwipeGesture(_ sender: CandidateWordsCollectionView) {
    if candidatesViewState.isCollapse() {
      keyboardContext.candidatesViewState = .expand
    }
  }

  /// 豆包风格 cell 的底部留白取决于自身高度，高度一变就重新布局。
  private var lastLayoutHeight: CGFloat = 0

  override public func layoutSubviews() {
    if bounds.height != lastLayoutHeight {
      lastLayoutHeight = bounds.height
      collectionViewLayout.invalidateLayout()
    }
    super.layoutSubviews()
  }

  func setupStyle(_ style: CandidateBarStyle) {
    self.style = style
    self.reloadData()
  }

  func combine() {
    self.rimeContext.$suggestions
      .receive(on: DispatchQueue.main)
      .sink { [weak self] suggestions in
        guard let self = self else { return }
        self.reloadData()
        if self.currentUserInputKey != self.rimeContext.userInputKey {
          self.currentUserInputKey = self.rimeContext.userInputKey
          if !suggestions.isEmpty {
            if self.candidatesViewState.isCollapse() {
              self.scrollToItem(at: IndexPath(item: 0, section: 0), at: .right, animated: false)
            } else {
              self.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: false)
            }
            return
          }
        }

        if suggestions.isEmpty, self.candidatesViewState != .collapse {
          self.candidatesViewState = .collapse
          self.keyboardContext.candidatesViewState = .collapse
          changeLayout(.collapse)
        }
      }
      .store(in: &subscriptions)

    keyboardContext.$candidatesViewState
      .receive(on: DispatchQueue.main)
      .sink { [weak self] state in
        guard let self = self else { return }
        guard self.candidatesViewState != state else { return }
        self.candidatesViewState = state
        changeLayout(state)
      }
      .store(in: &subscriptions)

    // 3.2.18: 英文联想候选变化时刷新（仅字母布局下数据源读它）。
    keyboardContext.englishSuggestionStore.$candidates
      .receive(on: DispatchQueue.main)
      .sink { [weak self] candidates in
        guard let self = self, self.usesEnglishSuggestions else { return }
        self.reloadData()
        // 3.2.32: 字母布局的候选不走 RIME，收不到上面 rimeContext.$suggestions
        // 的空列表回调。展开候选区后点选英文候选（store.apply 清空候选）时
        // 状态卡在 expand：键盘视图被 RootView 移除、工具栏撑满，只剩收起
        // 键盘按钮停在中间。候选清空时与九宫格同口径收回收起态并恢复键盘。
        if candidates.isEmpty, self.candidatesViewState != .collapse {
          self.candidatesViewState = .collapse
          self.keyboardContext.candidatesViewState = .collapse
          self.changeLayout(.collapse)
        }
      }
      .store(in: &subscriptions)

    // 3.2.18: 布局切换后数据源换源，立即重载，避免残留上一布局的候选。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.reloadData()
      }
      .store(in: &subscriptions)

    // 3.2.37: 粘贴板提示出现/消失时刷新候选列表。
    keyboardContext.pasteboardHintStore.$hintCandidate
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.reloadData()
      }
      .store(in: &subscriptions)
  }

  func changeLayout(_ state: CandidateBarView.State) {
    if state.isCollapse() {
      setCollectionViewLayout(self.horizontalLayout, animated: false) { [unowned self] _ in
        self.alwaysBounceHorizontal = true
        self.alwaysBounceVertical = false
        self.contentOffset = .zero
      }
    } else {
      setCollectionViewLayout(self.verticalLayout, animated: false) { [unowned self] _ in
        self.alwaysBounceHorizontal = false
        self.alwaysBounceVertical = true
        self.contentOffset = .zero
      }
    }
  }
}

// MARK: - UICollectionViewDataSource

extension CandidateWordsCollectionView: UICollectionViewDataSource {
  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    displayedSuggestions.count
  }

  public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar
    let showIndex = toolbarConfig?.displayIndexOfCandidateWord
    let showComment = toolbarConfig?.displayCommentOfCandidateWord
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CandidateWordCell.identifier, for: indexPath)
    if let cell = cell as? CandidateWordCell, indexPath.item < displayedSuggestions.count {
      let candidate = displayedSuggestions[indexPath.item]
      cell.updateWithCandidateSuggestion(candidate, style: style, showIndex: showIndex, showComment: showComment)
    }
    return cell
  }
}

// MAKE: - UICollectionViewDelegate

extension CandidateWordsCollectionView: UICollectionViewDelegate {
  /// 向下划动到达阈值时获取下一页数据
//  public func scrollViewDidScroll(_ scrollView: UIScrollView) {
//    let threshold: CGFloat = 50.0
//    let contentOffset = scrollView.contentOffset.y
//    let maximumOffset = scrollView.contentSize.height - scrollView.frame.size.height
//    if (maximumOffset - contentOffset <= threshold) && (maximumOffset - contentOffset != -5.0) {
//      rimeContext.nextPage()
//    }
//  }
  public func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
    if usesEnglishSuggestions { return }
    let pasteOffset = pasteboardHintCandidate == nil ? 0 : 1
    let normalIndex = indexPath.item - pasteOffset
    guard normalIndex >= 0 else { return }
    if normalIndex + 1 >= rimeContext.suggestions.count {
      rimeContext.nextPage()
    }
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    guard let _ = collectionView.cellForItem(at: indexPath) else { return }
    let items = displayedSuggestions
    guard indexPath.item < items.count else { return }
    let selected = items[indexPath.item]
    let pasteOffset = pasteboardHintCandidate == nil ? 0 : 1
    // 用于触发反馈
    actionHandler.handle(.press, on: .character(""))
    if selected.isPasteboardHint {
      keyboardContext.pasteboardHintStore.selectHint(into: keyboardContext.textDocumentProxy)
      return
    }
    // 3.2.37: 点选普通候选时粘贴项也让位。
    keyboardContext.pasteboardHintStore.dismissHint()
    if usesEnglishSuggestions {
      // 3.2.18/3.2.33: 英文联想点选 = 删掉已打的部分词、换成所选词，并在词后补一个空格。
      keyboardContext.englishSuggestionStore.apply(selected, to: keyboardContext.textDocumentProxy)
      return
    }
    // 3.2.55: 传候选自带 index（前缀学习候选为负数、Rime 候选为引擎索引），
    // 不能用展示位置，否则置顶候选会把后面候选整体错位。
    _ = pasteOffset
    self.rimeContext.selectCandidate(index: selected.index)
  }

  public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
    if let cell = collectionView.cellForItem(at: indexPath) {
      cell.isHighlighted = true
    }
  }
}

// MAKE: - UICollectionViewDelegateFlowLayout

extension CandidateWordsCollectionView: UICollectionViewDelegateFlowLayout {
  /// 豆包风格横向候选（r4 真机几何，见 DoubaoCandidateMetrics）：只管收起状态，展开后沿用原布局。
  private var usesDoubaoCollapsedLayout: Bool {
    keyboardContext.isDoubaoStyleEnabled && keyboardContext.deviceType == .phone && !keyboardContext.isKeyboardFloating
      && !keyboardContext.enableEmbeddedInputMode && candidatesViewState.isCollapse()
  }

  /// 液态玻璃竖屏新几何（与 CandidateBarView.usesLiquidGlassDividerLayout 同一组条件）。
  /// 字母布局英文联想无拼音行，不扣拼音行与下方留空。
  private var usesLiquidGlassDividerLayout: Bool {
    keyboardContext.isLiquidGlassEnabled
      && keyboardContext.deviceType == .phone
      && !keyboardContext.isKeyboardFloating
      && keyboardContext.interfaceOrientation.isPortrait
      && !keyboardContext.enableEmbeddedInputMode
      && keyboardContext.swipePaging
      && !keyboardContext.keyboardType.isAlphabetic
  }

  private var doubaoCellHeight: CGFloat {
    DoubaoCandidateMetrics.cellHeight * DoubaoCandidateMetrics.verticalScale(toolbarHeight: keyboardContext.heightOfToolbar, portraitWidth: keyboardContext.doubaoPortraitWidth)
  }

  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
    if usesDoubaoCollapsedLayout {
      // 候选区顶即 cell 顶；下方余量全放进底部留白，cell 不再被垂直居中。
      return UIEdgeInsets(top: 0, left: 0, bottom: max(0, bounds.height - doubaoCellHeight), right: 0)
    }
    // 上留白 1pt：候选区 25pt = 留白 1pt + cell 24pt，正好放下；旧值 6pt 是 50pt 工具栏时代的，40pt 下会把 cell 顶出底边 4pt
    return UIEdgeInsets(top: 1, left: 0, bottom: 0, right: 0)
  }

  // 询问委托一个部分连续的行或列之间的间距。
  // 对于一个垂直滚动的网格，这个值表示连续的行之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表连续的列之间的最小间距。
  // 这个间距不应用于标题和第一行之间的空间或最后一行和页脚之间的空间。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumLineSpacingForSectionAt section: Int) -> CGFloat {
    return 3
  }

  // 向委托询问某部分的行或列中连续项目之间的间距。
  // 你对这个方法的实现可以返回一个固定的值或者为每个部分返回不同的间距值。
  // 对于一个垂直滚动的网格，这个值代表了同一行中项目之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表同一列中项目之间的最小间距。
  // 这个间距是用来计算单行可以容纳多少个项目的，但是在确定了项目的数量之后，实际的间距可能会被向上调整。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumInteritemSpacingForSectionAt section: Int) -> CGFloat {
    let isVerticalLayout: Bool = !self.candidatesViewState.isCollapse()
    if isVerticalLayout {
      return 1
    }
    if usesDoubaoCollapsedLayout {
      return DoubaoCandidateMetrics.interitemSpacing * keyboardContext.doubaoPortraitWidth / 440
    }
    return 5
  }

  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
    let isVerticalLayout: Bool = !self.candidatesViewState.isCollapse()
    let heightOfCodingArea: CGFloat =
      (keyboardContext.enableEmbeddedInputMode || keyboardContext.keyboardType.isAlphabetic)
        ? 0 : keyboardContext.heightOfCodingArea
    // 候选 cell 高 = 工具栏 − 拼音行 − 上留白 1pt；液态玻璃竖屏再扣拼音下方留空，
    // 使 cell 与候选区实际高度匹配（展开态同样扣，保持旧展开态行高）。
    let liquidGlassGap: CGFloat = usesLiquidGlassDividerLayout ? CandidateBarView.liquidGlassDividerGap : 0
    let heightOfToolbar: CGFloat = keyboardContext.heightOfToolbar - heightOfCodingArea - 1 - liquidGlassGap

    guard indexPath.item < displayedSuggestions.count else { return .zero }
    let candidate = displayedSuggestions[indexPath.item]
    let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar
    let showComment = toolbarConfig?.displayCommentOfCandidateWord ?? false
    let showIndex = toolbarConfig?.displayIndexOfCandidateWord ?? false

    // 为 cell 内容增加左右间距, 对应 cell 的 leading, trailing 的约束
    let intrinsicHorizontalMargin: CGFloat = usesDoubaoCollapsedLayout
      ? DoubaoCandidateMetrics.cellHorizontalPadding * keyboardContext.doubaoPortraitWidth / 440
      : 14

    // 60 为下拉状态按钮宽度, 220 是 横屏时需要减去全面屏两侧的宽度(注意：这里忽略的非全面屏)
    let maxWidth: CGFloat = UIScreen.main.bounds.width - ((self.window?.screen.interfaceOrientation == .portrait) ? 60 : 220)

    let attributeString = candidate.attributeString(showIndex: showIndex, showComment: showComment, style: style)

    // 60 是下拉箭头按键的宽度，垂直滑动的 label 在超出宽度时，文字折叠
    let targetWidth: CGFloat = maxWidth - (isVerticalLayout ? 60 : 0)

    var titleLabelSize = UILabel.estimatedAttributeSize(attributeString, targetSize: CGSize(width: targetWidth, height: 0))

    if attributeString.string.count == 1, let minWidth = UILabel.fontSizeAndMinWidthMapping[style.candidateTextFont.pointSize.rounded()] {
      titleLabelSize.width = minWidth
    }

    let width = titleLabelSize.width + intrinsicHorizontalMargin
    return CGSize(
      // 垂直布局下，cell 宽度不能大于屏幕宽度
      width: isVerticalLayout ? min(width, maxWidth) : width,
      height: usesDoubaoCollapsedLayout ? doubaoCellHeight : heightOfToolbar
    )
  }
}

public extension UILabel {
  /// 字体大小与最小宽度映射
  /// 最小宽度是由单个 emoji 表情计算得出, 比如：🉐，
  /// 因为单个 emoji 表情的宽度比单个汉字的宽度大，所以使用 emoji 作为最小宽度
  /// key: 字体大小
  /// value: 最小宽度
  static let fontSizeAndMinWidthMapping: [CGFloat: CGFloat] = [
    10: 14,
    11: 16,
    12: 17,
    13: 19,
    14: 20,
    15: 21,
    16: 23,
    17: 23,
    18: 24,
    19: 24,
    20: 25,
    21: 26,
    22: 26,
    23: 27,
    24: 27,
    25: 28,
    26: 30,
    27: 31,
    28: 32,
    29: 33,
    30: 34,
  ]

  static var tempLabelForCalc: UILabel = {
    let label = UILabel()
    label.numberOfLines = 1
    return label
  }()

  static func estimatedSize(_ text: String, targetSize: CGSize = .zero, font: UIFont? = nil) -> CGSize {
    tempLabelForCalc.attributedText = nil
    tempLabelForCalc.text = text
    if let font = font {
      tempLabelForCalc.font = font
    }
    return tempLabelForCalc.sizeThatFits(targetSize)
  }

  static func estimatedAttributeSize(_ text: NSAttributedString, targetSize: CGSize = .zero) -> CGSize {
    tempLabelForCalc.text = nil
    tempLabelForCalc.attributedText = text
    return tempLabelForCalc.sizeThatFits(targetSize)
  }
}
