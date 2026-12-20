//
//  CadidatesPagingView.swift
//
//
//  Created by morse on 2023/11/18.
//

import Combine
import HamsterKit
import OSLog
import UIKit

/// 候选栏手动分页视图
/// 固定每页最多10个候选字，具体数量由 default.yaml 中 menu -> page_size 控制
class CandidatesPagingCollectionView: UICollectionView {
  var style: CandidateBarStyle

  /// RIME 上下文
  let rimeContext: RimeContext

  let keyboardContext: KeyboardContext

  let actionHandler: KeyboardActionHandler

  var subscriptions = Set<AnyCancellable>()

  /// 水平滚动方向布局
  let horizontalLayout: UICollectionViewLayout

  /// 候选栏状态
  var candidatesViewState: CandidateBarView.State

  /// 当前用户输入，用来判断滚动候选栏是否滚动到首个首选字
  var currentUserInputKey: String = ""

  private var diffableDataSource: UICollectionViewDiffableDataSource<Int, CandidateSuggestion>! = nil

  /// 3.2.37: 正常候选（不含粘贴项），供拼接/刷新快照用。
  private var normalCandidates: [CandidateSuggestion] = []

  /// 3.2.37: 粘贴板提示项（仅非豆包分支展示）。
  private var pasteboardHintCandidate: CandidateSuggestion? {
    guard !keyboardContext.isDoubaoStyleEnabled else { return nil }
    return keyboardContext.pasteboardHintStore.hintCandidate
  }

  private var displayedCandidates: [CandidateSuggestion] {
    guard let hint = pasteboardHintCandidate else { return normalCandidates }
    return [hint] + normalCandidates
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

    super.init(frame: .zero, collectionViewLayout: horizontalLayout)

    self.delegate = self
    self.diffableDataSource = makeDataSource()

    // init data
    var snapshot = NSDiffableDataSourceSnapshot<Int, CandidateSuggestion>()
    snapshot.appendSections([0])
    snapshot.appendItems([], toSection: 0)
    diffableDataSource.apply(snapshot, animatingDifferences: false)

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
    self.alwaysBounceHorizontal = false
    self.alwaysBounceVertical = false

    combine()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setupStyle(_ style: CandidateBarStyle) {
    self.style = style

    // 重新加载数据
    reloadDiffableDataSource()
  }

  /// 构建数据源
  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, CandidateSuggestion> {
    let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar
    let showIndex = toolbarConfig?.displayIndexOfCandidateWord
    let showComment = toolbarConfig?.displayCommentOfCandidateWord

    let candidateWordCellRegistration = UICollectionView.CellRegistration<CandidateWordCell, CandidateSuggestion>
    { [unowned self] cell, _, candidateSuggestion in
      cell.updateWithCandidateSuggestion(
        candidateSuggestion,
        style: style,
        showIndex: showIndex,
        showComment: showComment
      )
    }

    let dataSource = UICollectionViewDiffableDataSource<Int, CandidateSuggestion>(collectionView: self) { collectionView, indexPath, candidateSuggestion in
      collectionView.dequeueConfiguredReusableCell(using: candidateWordCellRegistration, for: indexPath, item: candidateSuggestion)
    }

    return dataSource
  }

  /// 3.2.37: 按当前候选 + 粘贴项重刷 diffable 快照。
  func applySnapshot() {
    var snapshot = NSDiffableDataSourceSnapshot<Int, CandidateSuggestion>()
    snapshot.appendSections([0])
    snapshot.appendItems(displayedCandidates, toSection: 0)
    diffableDataSource.applySnapshotUsingReloadData(snapshot)
  }

  /// 3.2.18: 把英文联想 store 的候选刷进 diffable 数据源（字母布局专用）。
  func applyEnglishSnapshot() {
    normalCandidates = keyboardContext.englishSuggestionStore.candidates
    applySnapshot()
  }

  func combine() {
    rimeContext.$rimeContext
      .receive(on: DispatchQueue.main)
      .sink { [weak self] context in
        guard let self = self else { return }
        // 3.2.18: 字母布局下候选栏归英文联想 store，Rime 候选不刷进来。
        guard !keyboardContext.keyboardType.isAlphabetic else { return }
        guard let context = context else { return }
        guard let highlightedIndex = context.menu?.highlightedCandidateIndex else { return }
        guard let pageCandidates = context.menu?.candidates else { return }
        let labels = context.labels ?? [String]()
        let selectKeys = (context.menu?.selectKeys ?? "").map { String($0) }
        var candidates = [CandidateSuggestion]()
        for (index, candidate) in pageCandidates.enumerated() {
          let suggestion = CandidateSuggestion(
            index: index,
            label: indexLabel(index, labels: labels, selectKeys: selectKeys),
            text: candidate.text,
            title: candidate.text,
            isAutocomplete: index == highlightedIndex,
            subtitle: candidate.comment
          )
          candidates.append(suggestion)
        }

        normalCandidates = candidates
        applySnapshot()
      }
      .store(in: &subscriptions)

    // 3.2.18: 英文联想候选变化时刷新（仅字母布局下生效）。
    keyboardContext.englishSuggestionStore.$candidates
      .receive(on: DispatchQueue.main)
      .sink { [weak self] candidates in
        guard let self = self, keyboardContext.keyboardType.isAlphabetic else { return }
        self.applyEnglishSnapshot()
        // 3.2.32: 同横向候选视图：英文候选清空时收回展开态，避免键盘区空着。
        if candidates.isEmpty, self.candidatesViewState != .collapse {
          self.candidatesViewState = .collapse
          self.keyboardContext.candidatesViewState = .collapse
        }
      }
      .store(in: &subscriptions)

    // 3.2.18: 布局切换时换源：切到字母布局刷英文联想（多为空），
    // 切回中文布局先清空残留英文候选，Rime 候选随下一次输入由上面的订阅刷回。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] type in
        guard let self = self else { return }
        if type.isAlphabetic {
          self.applyEnglishSnapshot()
        } else {
          self.normalCandidates = []
          self.applySnapshot()
        }
      }
      .store(in: &subscriptions)

    // 3.2.37: 粘贴板提示出现/消失时刷新候选列表。
    keyboardContext.pasteboardHintStore.$hintCandidate
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.applySnapshot()
      }
      .store(in: &subscriptions)
  }

  /// 显示 index 对应的 label
  /// 优先级：labels > selectKeys > index
  func indexLabel(_ index: Int, labels: [String], selectKeys: [String]) -> String {
    if index < labels.count, !labels[index].isEmpty {
      return labels[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if index < selectKeys.count, !selectKeys[index].isEmpty {
      return selectKeys[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return "\(index + 1)"
  }

  func reloadDiffableDataSource() {
    var snapshot = self.diffableDataSource.snapshot()
    snapshot.reloadSections([0])
    self.diffableDataSource.apply(snapshot, animatingDifferences: false)
  }
}

// MAKE: - UICollectionViewDelegate

extension CandidatesPagingCollectionView: UICollectionViewDelegate {
  public func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
    if keyboardContext.keyboardType.isAlphabetic { return }
    let pasteOffset = pasteboardHintCandidate == nil ? 0 : 1
    let normalIndex = indexPath.item - pasteOffset
    guard normalIndex >= 0, normalIndex < normalCandidates.count else { return }
    if normalIndex + 1 == normalCandidates.count {
      rimeContext.nextPage()
    }
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    guard let _ = collectionView.cellForItem(at: indexPath) else { return }
    guard let item = diffableDataSource.itemIdentifier(for: indexPath) else { return }
    let pasteOffset = pasteboardHintCandidate == nil ? 0 : 1
    // 用于触发反馈
    actionHandler.handle(.press, on: .character(""))
    if item.isPasteboardHint {
      keyboardContext.pasteboardHintStore.selectHint(into: keyboardContext.textDocumentProxy)
      return
    }
    // 3.2.37: 点选普通候选时粘贴项也让位。
    keyboardContext.pasteboardHintStore.dismissHint()
    if keyboardContext.keyboardType.isAlphabetic {
      // 3.2.18/3.2.33: 英文联想点选 = 删掉已打的部分词、换成所选词，并在词后补一个空格。
      keyboardContext.englishSuggestionStore.apply(item, to: keyboardContext.textDocumentProxy)
      return
    }
    // 3.2.55: 传候选自带 index（前缀学习候选为负数、Rime 候选为引擎索引），
    // 不能用展示位置，否则置顶候选会把后面候选整体错位。
    _ = pasteOffset
    self.rimeContext.selectCandidate(index: item.index)
  }

  public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
    if let cell = collectionView.cellForItem(at: indexPath) {
      cell.isHighlighted = true
    }
  }
}

// MAKE: - UICollectionViewDelegateFlowLayout

extension CandidatesPagingCollectionView: UICollectionViewDelegateFlowLayout {
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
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
    return 5
  }

  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
    let isVerticalLayout: Bool = !self.candidatesViewState.isCollapse()
    let heightOfCodingArea: CGFloat =
      (keyboardContext.enableEmbeddedInputMode || keyboardContext.keyboardType.isAlphabetic)
        ? 0 : keyboardContext.heightOfCodingArea
    // 候选 cell 24pt：工具栏 40pt − 拼音行 15pt − 上留白 1pt；18pt 候选字行高约 21.6pt，上下各留约 1.2pt
    let heightOfToolbar: CGFloat = keyboardContext.heightOfToolbar - heightOfCodingArea - 1

    let candidate = diffableDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar

    let showComment = toolbarConfig?.displayCommentOfCandidateWord ?? false
    let showIndex = toolbarConfig?.displayIndexOfCandidateWord ?? false

    // 为 cell 内容增加左右间距, 对应 cell 的 leading, trailing 的约束
    let intrinsicHorizontalMargin: CGFloat = 14

    // 60 为下拉状态按钮宽度, 220 是 横屏时需要减去全面屏两侧的宽度(注意：这里忽略的非全面屏)
    let maxWidth: CGFloat = UIScreen.main.bounds.width - ((self.window?.screen.interfaceOrientation == .portrait) ? 60 : 220)

    let attributeString = candidate.attributeString(showIndex: showIndex, showComment: showComment, style: style)

    // 60 是下拉箭头按键的宽度，垂直滑动的 label 在超出宽度时，文字折叠
    let targetWidth: CGFloat = maxWidth - (isVerticalLayout ? 60 : 0)

    var titleLabelSize = UILabel.estimatedAttributeSize(attributeString, targetSize: CGSize(width: targetWidth, height: 0))

    if attributeString.string.count == 1, let minWidth = UILabel.fontSizeAndMinWidthMapping[style.candidateTextFont.pointSize] {
      titleLabelSize.width = minWidth
    }

    let width = titleLabelSize.width + intrinsicHorizontalMargin
    return CGSize(
      // 垂直布局下，cell 宽度不能大于屏幕宽度
      width: isVerticalLayout ? min(width, maxWidth) : width,
      height: heightOfToolbar
    )
  }
}
