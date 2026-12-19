//
//  AIPolishPanelView.swift
//  HamsterKeyboardKit
//
//  AI 润色结果面板（3.2.43 最小闭环，3.2.44 结果区改可滚动视图并
//  四边关闭 iOS 26 scroll edge effect，防首行模糊）：占满整个键盘，
//  按钮 取消 / 重新润色 / 替换。只负责展示与回调，状态由控制器协调器持有。
//

import UIKit

final class AIPolishPanelView: UIView {
  var onCancel: (() -> Void)?
  var onRetry: (() -> Void)?
  var onReplace: (() -> Void)?

  private let titleLabel = UILabel()
  private let statusLabel = UILabel()
  private let scrollView = UIScrollView()
  private let resultLabel = UILabel()
  private let cancelButton = UIButton(type: .system)
  private let retryButton = UIButton(type: .system)
  private let replaceButton = UIButton(type: .system)

  override init(frame: CGRect) {
    super.init(frame: frame)
    setup()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func setup() {
    backgroundColor = .systemBackground

    titleLabel.text = "AI 润色"
    titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
    titleLabel.textAlignment = .center

    statusLabel.font = .systemFont(ofSize: 15)
    statusLabel.textColor = .secondaryLabel
    statusLabel.textAlignment = .center
    statusLabel.numberOfLines = 0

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

    cancelButton.setTitle("取消", for: .normal)
    retryButton.setTitle("重新润色", for: .normal)
    replaceButton.setTitle("替换", for: .normal)
    cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
    retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
    replaceButton.addTarget(self, action: #selector(replaceTapped), for: .touchUpInside)

    let buttonRow = UIStackView(arrangedSubviews: [cancelButton, retryButton, replaceButton])
    buttonRow.axis = .horizontal
    buttonRow.distribution = .fillEqually
    buttonRow.spacing = 12

    let stack = UIStackView(arrangedSubviews: [titleLabel, statusLabel, scrollView, buttonRow])
    stack.axis = .vertical
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)

    scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
    scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      stack.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
      buttonRow.heightAnchor.constraint(equalToConstant: 44),

      resultLabel.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
      resultLabel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 4),
      resultLabel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -4),
      resultLabel.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -8),
      resultLabel.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -8),
    ])
  }

  func showLoading() {
    statusLabel.isHidden = false
    statusLabel.text = "润色中……"
    scrollView.isHidden = true
    resultLabel.text = ""
    retryButton.isEnabled = false
    replaceButton.isEnabled = false
  }

  func showResult(_ text: String) {
    statusLabel.isHidden = true
    statusLabel.text = nil
    scrollView.isHidden = false
    resultLabel.text = text
    scrollView.setContentOffset(.zero, animated: false)
    retryButton.isEnabled = true
    replaceButton.isEnabled = true
  }

  func showError(_ message: String) {
    statusLabel.isHidden = false
    statusLabel.text = message
    scrollView.isHidden = true
    retryButton.isEnabled = true
    replaceButton.isEnabled = false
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
