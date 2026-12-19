//
//  AIPolishPanelView.swift
//  HamsterKeyboardKit
//
//  AI 润色结果面板（3.2.43 最小闭环，3.2.44 结果区改可滚动视图并
//  四边关闭 iOS 26 scroll edge effect，3.2.46 润色中隐藏所有按键并
//  居中「润色中」、失败只留具体原因+取消、结果占满整个键盘）。
//  只负责展示与回调，状态由控制器协调器持有。
//

import UIKit

final class AIPolishPanelView: UIView {
  var onCancel: (() -> Void)?
  var onRetry: (() -> Void)?
  var onReplace: (() -> Void)?

  private let statusLabel = UILabel()
  private let scrollView = UIScrollView()
  private let resultLabel = UILabel()
  private let cancelButton = UIButton(type: .system)
  private let retryButton = UIButton(type: .system)
  private let replaceButton = UIButton(type: .system)
  private let buttonRow = UIStackView()
  private var scrollBottomToButton: NSLayoutConstraint!
  private var scrollBottomToSafe: NSLayoutConstraint!

  override init(frame: CGRect) {
    super.init(frame: frame)
    setup()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func setup() {
    backgroundColor = .systemBackground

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
    addSubview(scrollView)

    cancelButton.setTitle("取消", for: .normal)
    retryButton.setTitle("重新润色", for: .normal)
    replaceButton.setTitle("替换", for: .normal)
    cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
    retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
    replaceButton.addTarget(self, action: #selector(replaceTapped), for: .touchUpInside)

    buttonRow.axis = .horizontal
    buttonRow.distribution = .fillEqually
    buttonRow.spacing = 12
    buttonRow.addArrangedSubview(cancelButton)
    buttonRow.addArrangedSubview(retryButton)
    buttonRow.addArrangedSubview(replaceButton)
    buttonRow.translatesAutoresizingMaskIntoConstraints = false
    addSubview(buttonRow)

    scrollBottomToButton = scrollView.bottomAnchor.constraint(
      equalTo: buttonRow.topAnchor, constant: -12)
    scrollBottomToSafe = scrollView.bottomAnchor.constraint(
      equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12)

    NSLayoutConstraint.activate([
      statusLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      statusLabel.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
      statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
      statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),

      scrollView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

      buttonRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      buttonRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      buttonRow.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
      buttonRow.heightAnchor.constraint(equalToConstant: 44),

      resultLabel.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
      resultLabel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 4),
      resultLabel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -4),
      resultLabel.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -8),
      resultLabel.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -8),
    ])

    scrollBottomToSafe.isActive = true
    scrollBottomToButton.isActive = false
  }

  private func setButtonsVisible(cancel: Bool, retry: Bool, replace: Bool) {
    cancelButton.isHidden = !cancel
    retryButton.isHidden = !retry
    replaceButton.isHidden = !replace
  }

  private func useFullHeightResultArea(_ full: Bool) {
    scrollBottomToButton.isActive = !full
    scrollBottomToSafe.isActive = full
  }

  func showLoading() {
    statusLabel.isHidden = false
    statusLabel.text = "润色中"
    scrollView.isHidden = true
    resultLabel.text = ""
    buttonRow.isHidden = true
    setButtonsVisible(cancel: false, retry: false, replace: false)
    useFullHeightResultArea(true)
  }

  func showResult(_ text: String) {
    statusLabel.isHidden = true
    statusLabel.text = nil
    scrollView.isHidden = false
    resultLabel.text = text
    scrollView.setContentOffset(.zero, animated: false)
    buttonRow.isHidden = false
    setButtonsVisible(cancel: true, retry: true, replace: true)
    useFullHeightResultArea(false)
  }

  func showError(_ message: String) {
    statusLabel.isHidden = false
    statusLabel.text = message
    scrollView.isHidden = true
    resultLabel.text = ""
    buttonRow.isHidden = false
    setButtonsVisible(cancel: true, retry: false, replace: false)
    useFullHeightResultArea(false)
  }

  @objc private func cancelTapped() {
    onCancel?()
  }

  @objc private func retryTapped() {
    onRetry?()
  }

  @objc private func replaceTapped() {
    onReplace?()
  }
}
