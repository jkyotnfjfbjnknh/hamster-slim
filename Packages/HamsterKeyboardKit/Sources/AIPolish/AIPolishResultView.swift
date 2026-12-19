//
//  AIPolishResultView.swift
//  HamsterKeyboardKit
//
//  3.2.43: AI 润色结果态 UI。
//  - 结果态占满整个键盘区域（盖住工具栏/候选栏与全部按键），
//    显示润色结果 + 「取消」「重新润色」「替换」三个按钮。
//  - 「取消」是必备的返回/取消路径：不替换任何文本，恢复按键区。
//  - 另带一个不拦截触摸的短提示条（正在润色 / 失败原因 / 放弃替换）。
//

import UIKit

final class AIPolishResultView: UIView {
  var onCancel: (() -> Void)?
  var onRetry: (() -> Void)?
  var onReplace: (() -> Void)?

  private let titleLabel: UILabel = {
    let label = UILabel()
    label.text = "AI 润色结果"
    label.font = UIFont.systemFont(ofSize: 13, weight: .medium)
    label.textColor = .secondaryLabel
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private let scrollView: UIScrollView = {
    let view = UIScrollView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.alwaysBounceVertical = true
    view.showsVerticalScrollIndicator = true
    view.contentInsetAdjustmentBehavior = .never
    // 3.2.44: iOS 26+ 的 scroll edge effect 会在滚动区顶部叠一层模糊/渐变，
    // 把结果第一行盖住；结果文字必须完整可读，四边全部关掉（同候选栏 3.2.27 修法）。
    if #available(iOS 26.0, *) {
      view.topEdgeEffect.isHidden = true
      view.bottomEdgeEffect.isHidden = true
      view.leftEdgeEffect.isHidden = true
      view.rightEdgeEffect.isHidden = true
    }
    return view
  }()

  private let resultLabel: UILabel = {
    let label = UILabel()
    label.numberOfLines = 0
    label.font = UIFont.systemFont(ofSize: 17)
    label.textColor = .label
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 3.2.46: 请求中态居中显示的「正在润色…」标签（整个结果面板区域居中）。
  private let polishingLabel: UILabel = {
    let label = UILabel()
    label.text = "正在润色…"
    label.font = UIFont.systemFont(ofSize: 16, weight: .medium)
    label.textColor = .secondaryLabel
    label.textAlignment = .center
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    label.isHidden = true
    return label
  }()

  /// 3.2.46: 失败态居中显示的具体失败原因。
  private let failureLabel: UILabel = {
    let label = UILabel()
    label.font = UIFont.systemFont(ofSize: 16, weight: .medium)
    label.textColor = .label
    label.textAlignment = .center
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    label.isHidden = true
    return label
  }()

  private lazy var cancelButton: UIButton = makeButton(title: "取消", background: .secondarySystemFill, titleColor: .label)
  private lazy var retryButton: UIButton = makeButton(title: "重新润色", background: .secondarySystemFill, titleColor: .label)
  private lazy var replaceButton: UIButton = makeButton(title: "替换", background: .systemBlue, titleColor: .white)

  private lazy var buttonStack: UIStackView = {
    let stack = UIStackView(arrangedSubviews: [cancelButton, retryButton, replaceButton])
    stack.axis = .horizontal
    stack.spacing = 10
    stack.distribution = .fillEqually
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .systemBackground
    isUserInteractionEnabled = true
    constructViewHierarchy()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func makeButton(title: String, background: UIColor, titleColor: UIColor) -> UIButton {
    let button = UIButton(type: .system)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setTitle(title, for: .normal)
    button.setTitleColor(titleColor, for: .normal)
    button.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .medium)
    button.backgroundColor = background
    button.layer.cornerRadius = 10
    button.layer.cornerCurve = .continuous
    button.heightAnchor.constraint(equalToConstant: 44).isActive = true
    return button
  }

  private func constructViewHierarchy() {
    addSubview(titleLabel)
    addSubview(scrollView)
    scrollView.addSubview(resultLabel)
    addSubview(buttonStack)
    addSubview(polishingLabel)
    addSubview(failureLabel)

    cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
    retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
    replaceButton.addTarget(self, action: #selector(replaceTapped), for: .touchUpInside)

    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

      scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
      scrollView.bottomAnchor.constraint(equalTo: buttonStack.topAnchor, constant: -10),

      resultLabel.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 2),
      resultLabel.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: 0),
      resultLabel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
      resultLabel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
      resultLabel.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32),

      buttonStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      buttonStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      buttonStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),

      polishingLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      polishingLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      polishingLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
      polishingLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

      failureLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      failureLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      failureLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
      failureLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
      failureLabel.bottomAnchor.constraint(lessThanOrEqualTo: buttonStack.topAnchor, constant: -10),
    ])
  }

  /// 3.2.46: 请求中态——结果面板区域中心显示「正在润色…」，并保留「取消」按钮
  /// 让用户能中止取文/请求返回正常输入法。
  func showPolishing() {
    titleLabel.isHidden = true
    scrollView.isHidden = true
    polishingLabel.isHidden = false
    failureLabel.isHidden = true
    buttonStack.isHidden = false
    cancelButton.isHidden = false
    retryButton.isHidden = true
    replaceButton.isHidden = true
  }

  /// 3.2.46: 失败态——面板中心显示具体失败原因，只保留「取消」按钮返回输入法。
  func showFailure(reason: String) {
    titleLabel.isHidden = true
    scrollView.isHidden = true
    polishingLabel.isHidden = true
    failureLabel.isHidden = false
    failureLabel.text = "润色失败\n\(reason)"
    buttonStack.isHidden = false
    cancelButton.isHidden = false
    retryButton.isHidden = true
    replaceButton.isHidden = true
  }

  func update(result: String) {
    titleLabel.isHidden = false
    scrollView.isHidden = false
    polishingLabel.isHidden = true
    failureLabel.isHidden = true
    buttonStack.isHidden = false
    cancelButton.isHidden = false
    retryButton.isHidden = false
    replaceButton.isHidden = false
    resultLabel.text = result
    scrollView.setContentOffset(.zero, animated: false)
  }

  @objc private func cancelTapped() { onCancel?() }
  @objc private func retryTapped() { onRetry?() }
  @objc private func replaceTapped() { onReplace?() }
}

/// 键盘上方的短提示条（不拦截触摸）。
final class AIPolishToastView: UIView {
  private let label: UILabel = {
    let label = UILabel()
    label.numberOfLines = 0
    label.textAlignment = .center
    label.font = UIFont.systemFont(ofSize: 13, weight: .medium)
    label.textColor = .white
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    translatesAutoresizingMaskIntoConstraints = false
    isUserInteractionEnabled = false
    backgroundColor = UIColor.black.withAlphaComponent(0.78)
    layer.cornerRadius = 12
    layer.cornerCurve = .continuous
    addSubview(label)
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: topAnchor, constant: 7),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func show(_ text: String) {
    label.text = text
    isHidden = false
    alpha = 1
  }

  func hide() {
    isHidden = true
    alpha = 0
  }
}
