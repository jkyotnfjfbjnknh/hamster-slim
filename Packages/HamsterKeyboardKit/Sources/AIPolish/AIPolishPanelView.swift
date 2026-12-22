//
//  AIPolishPanelView.swift
//  HamsterKeyboardKit
//
//  AI 润色结果面板（3.2.43 最小闭环，3.2.44 结果区改可滚动视图并
//  四边关闭 iOS 26 scroll edge effect，3.2.46 润色中隐藏所有按键并
//  居中「润色中」、失败只留具体原因+取消、结果占满整个键盘）。
//  3.2.49/b59 临时日志版：结果/失败面板内加可滚动日志区与「复制日志」
//  按钮（临时，坐实宿主取文行为后下一版移除）；本版对日志显示限长并在
//  「润色中」不渲染日志（懒加载），防止长文本日志压垮主线程/内存；
//  只负责展示与回调，状态由控制器协调器持有。
//

import UIKit

final class AIPolishPanelView: UIView {
  var onCancel: (() -> Void)?
  var onReplace: (() -> Void)?

  private let statusLabel = UILabel()
  private let scrollView = UIScrollView()
  private let resultLabel = UILabel()
  private let debugLogLabel = UILabel()
  private let cancelButton = UIButton(type: .system)
  private let copyResultButton = UIButton(type: .system)
  private let replaceButton = UIButton(type: .system)
  private let copyLogButton = UIButton(type: .system)
  private let buttonRow = UIStackView()
  private var scrollBottomToButton: NSLayoutConstraint!
  private var scrollBottomToSafe: NSLayoutConstraint!
  private var statusCenterY: NSLayoutConstraint!
  private var statusTop: NSLayoutConstraint!
  private var scrollTopToSafe: NSLayoutConstraint!
  private var scrollTopToStatus: NSLayoutConstraint!
  private var debugLogText = ""
  private var isShowingLoading = false
  /// 面板最多渲染的日志字符数（首尾截取，完整限长日志仍可复制）。
  private static let maxDisplayCharacters = 4000

  override init(frame: CGRect) {
    super.init(frame: frame)
    setup()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func setup() {
    backgroundColor = .systemBackground
    layer.cornerRadius = 16
    layer.cornerCurve = .continuous
    clipsToBounds = true

    statusLabel.font = .systemFont(ofSize: 16)
    statusLabel.textColor = .secondaryLabel
    statusLabel.textAlignment = .center
    statusLabel.numberOfLines = 0
    statusLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(statusLabel)

    // 3.2.44: 结果区改可滚动视图，防长文被压缩/首行被 scroll edge effect 模糊。
    scrollView.isScrollEnabled = true
    scrollView.alwaysBounceVertical = true
    scrollView.showsVerticalScrollIndicator = true
    scrollView.backgroundColor = .clear
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    // 仿 CandidateWordsCollectionView 现有写法：iOS 26+ 四边全关。
    if #available(iOS 26.0, *) {
      scrollView.topEdgeEffect.isHidden = true
      scrollView.bottomEdgeEffect.isHidden = true
      scrollView.leftEdgeEffect.isHidden = true
      scrollView.rightEdgeEffect.isHidden = true
    }

    resultLabel.numberOfLines = 0
    resultLabel.font = .systemFont(ofSize: 16)
    resultLabel.textColor = .label
    resultLabel.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(resultLabel)

    // 3.2.49/b59 临时日志版：可滚动日志区（小号等宽字，位于结果下方）。
    debugLogLabel.numberOfLines = 0
    debugLogLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    debugLogLabel.textColor = .secondaryLabel
    debugLogLabel.backgroundColor = .secondarySystemBackground
    debugLogLabel.layer.cornerRadius = 6
    debugLogLabel.clipsToBounds = true
    debugLogLabel.isHidden = true
    debugLogLabel.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(debugLogLabel)
    addSubview(scrollView)

    cancelButton.setTitle("取消", for: .normal)
    copyResultButton.setTitle("复制", for: .normal)
    replaceButton.setTitle("替换", for: .normal)
    copyLogButton.setTitle("复制日志", for: .normal)
    cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
    copyResultButton.addTarget(self, action: #selector(copyResultTapped), for: .touchUpInside)
    replaceButton.addTarget(self, action: #selector(replaceTapped), for: .touchUpInside)
    copyLogButton.addTarget(self, action: #selector(copyLogTapped), for: .touchUpInside)

    buttonRow.axis = .horizontal
    buttonRow.distribution = .fillEqually
    buttonRow.spacing = 12
    buttonRow.addArrangedSubview(cancelButton)
    buttonRow.addArrangedSubview(copyResultButton)
    buttonRow.addArrangedSubview(replaceButton)
    buttonRow.addArrangedSubview(copyLogButton)
    buttonRow.translatesAutoresizingMaskIntoConstraints = false
    addSubview(buttonRow)

    scrollBottomToButton = scrollView.bottomAnchor.constraint(
      equalTo: buttonRow.topAnchor, constant: -12)
    scrollBottomToSafe = scrollView.bottomAnchor.constraint(
      equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12)
    statusCenterY = statusLabel.centerYAnchor.constraint(
      equalTo: safeAreaLayoutGuide.centerYAnchor)
    statusTop = statusLabel.topAnchor.constraint(
      equalTo: safeAreaLayoutGuide.topAnchor, constant: 8)
    scrollTopToSafe = scrollView.topAnchor.constraint(
      equalTo: safeAreaLayoutGuide.topAnchor, constant: 8)
    scrollTopToStatus = scrollView.topAnchor.constraint(
      equalTo: statusLabel.bottomAnchor, constant: 8)

    NSLayoutConstraint.activate([
      statusLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
      statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),

      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

      buttonRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      buttonRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      buttonRow.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
      buttonRow.heightAnchor.constraint(equalToConstant: 44),

      resultLabel.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
      resultLabel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 4),
      resultLabel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -4),
      resultLabel.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -8),

      debugLogLabel.topAnchor.constraint(equalTo: resultLabel.bottomAnchor, constant: 12),
      debugLogLabel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 4),
      debugLogLabel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -4),
      debugLogLabel.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -8),
      debugLogLabel.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -8),
    ])

    statusCenterY.isActive = true
    statusTop.isActive = false
    scrollTopToSafe.isActive = true
    scrollTopToStatus.isActive = false
    scrollBottomToSafe.isActive = true
    scrollBottomToButton.isActive = false
  }

  private func setButtonsVisible(cancel: Bool, copy: Bool, replace: Bool, copyLog: Bool) {
    cancelButton.isHidden = !cancel
    copyResultButton.isHidden = !copy
    replaceButton.isHidden = !replace
    copyLogButton.isHidden = !copyLog
  }

  private func useFullHeightResultArea(_ full: Bool) {
    if full {
      scrollBottomToButton.isActive = false
      scrollBottomToSafe.isActive = true
    } else {
      scrollBottomToSafe.isActive = false
      scrollBottomToButton.isActive = true
    }
  }

  private func useStatusTopLayout(_ top: Bool) {
    if top {
      statusCenterY.isActive = false
      statusTop.isActive = true
      scrollTopToSafe.isActive = false
      scrollTopToStatus.isActive = true
    } else {
      scrollTopToStatus.isActive = false
      scrollTopToSafe.isActive = true
      statusTop.isActive = false
      statusCenterY.isActive = true
    }
  }

  /// 日志显示限长：超长只渲染首尾，避免 UILabel 长文本布局/字形缓存压垮主线程；
  /// 复制按钮仍拿 debugLogText（控制器已按 maxLogCharacters 限长）。
  private static func truncatedForDisplay(_ text: String) -> String {
    guard text.count > maxDisplayCharacters else { return text }
    let headCount = maxDisplayCharacters / 2
    let tailCount = maxDisplayCharacters - headCount
    return String(text.prefix(headCount))
      + "\n…（日志过长，仅显示首尾；点「复制日志」取完整）…\n"
      + String(text.suffix(tailCount))
  }

  /// 更新临时日志文本（控制器每追加一行调用；面板隐藏/润色中只记不渲染）。
  func setDebugLog(_ text: String) {
    debugLogText = text
    if !isShowingLoading {
      debugLogLabel.text = Self.truncatedForDisplay(text)
    }
  }

  func showLoading() {
    isShowingLoading = true
    statusLabel.isHidden = false
    statusLabel.text = "润色中"
    scrollView.isHidden = true
    resultLabel.text = ""
    resultLabel.isHidden = false
    debugLogLabel.isHidden = true
    debugLogLabel.text = ""
    buttonRow.isHidden = true
    setButtonsVisible(cancel: false, copy: false, replace: false, copyLog: false)
    useStatusTopLayout(false)
    useFullHeightResultArea(true)
  }

  func showResult(_ text: String) {
    isShowingLoading = false
    statusLabel.isHidden = true
    statusLabel.text = nil
    scrollView.isHidden = false
    resultLabel.isHidden = false
    resultLabel.text = text
    copyResultButton.setTitle("复制", for: .normal)
    debugLogLabel.isHidden = true
    debugLogLabel.text = ""
    scrollView.setContentOffset(.zero, animated: false)
    buttonRow.isHidden = false
    setButtonsVisible(cancel: true, copy: true, replace: true, copyLog: false)
    useStatusTopLayout(false)
    useFullHeightResultArea(false)
  }

  func showError(_ message: String) {
    isShowingLoading = false
    statusLabel.isHidden = false
    statusLabel.text = message
    scrollView.isHidden = false
    resultLabel.isHidden = true
    resultLabel.text = ""
    debugLogLabel.isHidden = true
    debugLogLabel.text = ""
    scrollView.setContentOffset(.zero, animated: false)
    buttonRow.isHidden = false
    setButtonsVisible(cancel: true, copy: false, replace: false, copyLog: false)
    useStatusTopLayout(true)
    useFullHeightResultArea(false)
  }

  @objc private func cancelTapped() {
    onCancel?()
  }

  @objc private func copyResultTapped() {
    guard let text = resultLabel.text, !text.isEmpty else { return }
    UIPasteboard.general.string = text
    copyResultButton.setTitle("已复制", for: .normal)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      self?.copyResultButton.setTitle("复制", for: .normal)
    }
  }

  @objc private func replaceTapped() {
    onReplace?()
  }

  /// 3.2.49/b59 临时日志版：把日志放进剪贴板（候选栏粘贴提示已有现成机制）。
  @objc private func copyLogTapped() {
    guard !debugLogText.isEmpty else { return }
    UIPasteboard.general.setItems(
      [["public.utf8-plain-text": debugLogText]],
      options: [
        .localOnly: true,
        .expirationDate: Date().addingTimeInterval(600),
      ])
    copyLogButton.setTitle("已复制", for: .normal)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      self?.copyLogButton.setTitle("复制日志", for: .normal)
    }
  }
}
