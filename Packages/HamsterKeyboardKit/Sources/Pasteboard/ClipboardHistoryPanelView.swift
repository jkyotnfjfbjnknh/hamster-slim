//
//  ClipboardHistoryPanelView.swift
//  HamsterKeyboardKit
//
//  3.2.66/b96: 剪贴板历史全键盘面板。
//  口径：
//  - 只负责展示与回调，数据由控制器/Store 持有。
//  - 左滑删除采用「先本地移除该行再回调 onDelete」，
//    避免 swipe 完成时数据源与行数不一致；监督者随后 reload 会以 Store 为准覆盖本地数组。
//  - 空列表显示提示；底部固定说明文案。
//

import UIKit

@MainActor
final class ClipboardHistoryPanelView: UIView, UITableViewDataSource, UITableViewDelegate {
  var onSelect: ((ClipboardHistoryItem) -> Void)?
  var onDelete: ((ClipboardHistoryItem) -> Void)?
  var onClose: (() -> Void)?

  private static let cellIdentifier = "ClipboardHistoryCell"

  private var items: [ClipboardHistoryItem] = []
  private var hasFullAccess: Bool = true

  private let headerStack = UIStackView()
  private let titleLabel = UILabel()
  private let doneButton = UIButton(type: .system)
  private let tableView = UITableView(frame: .zero, style: .plain)
  private let emptyLabel = UILabel()
  private let footerLabel = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    setup()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - 布局

  private func setup() {
    backgroundColor = .systemBackground
    layer.cornerRadius = 16
    layer.cornerCurve = .continuous
    clipsToBounds = true

    titleLabel.text = "历史"
    titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
    titleLabel.textColor = .label
    titleLabel.setContentHuggingPriority(.required, for: .horizontal)
    titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    doneButton.setTitle("完成", for: .normal)
    doneButton.titleLabel?.font = .systemFont(ofSize: 15)
    doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
    doneButton.setContentHuggingPriority(.required, for: .horizontal)
    doneButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    let spacer = UIView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

    headerStack.axis = .horizontal
    headerStack.alignment = .center
    headerStack.spacing = 8
    headerStack.addArrangedSubview(titleLabel)
    headerStack.addArrangedSubview(spacer)
    headerStack.addArrangedSubview(doneButton)
    headerStack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(headerStack)

    tableView.register(
      UITableViewCell.self,
      forCellReuseIdentifier: Self.cellIdentifier
    )
    tableView.dataSource = self
    tableView.delegate = self
    tableView.rowHeight = 44
    tableView.estimatedRowHeight = 44
    tableView.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    tableView.backgroundColor = .systemBackground
    tableView.alwaysBounceVertical = true
    tableView.showsVerticalScrollIndicator = true
    tableView.contentInsetAdjustmentBehavior = .never
    tableView.translatesAutoresizingMaskIntoConstraints = false

    // iOS 26 scroll edge effect 四边关闭（仿 AIPolishPanelView 写法）。
    if #available(iOS 26.0, *) {
      tableView.topEdgeEffect.isHidden = true
      tableView.bottomEdgeEffect.isHidden = true
      tableView.leftEdgeEffect.isHidden = true
      tableView.rightEdgeEffect.isHidden = true
    }

    addSubview(tableView)

    emptyLabel.font = .systemFont(ofSize: 14)
    emptyLabel.textColor = .secondaryLabel
    emptyLabel.textAlignment = .center
    emptyLabel.numberOfLines = 0
    emptyLabel.isHidden = true
    emptyLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(emptyLabel)

    footerLabel.text = "仅记录键盘打开时检测到的复制内容；连续复制多份只保留最后一份。"
    footerLabel.font = .systemFont(ofSize: 11)
    footerLabel.textColor = .secondaryLabel
    footerLabel.textAlignment = .center
    footerLabel.numberOfLines = 0
    footerLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(footerLabel)

    NSLayoutConstraint.activate([
      headerStack.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8),
      headerStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      headerStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      headerStack.heightAnchor.constraint(equalToConstant: 36),

      tableView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 4),
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
      tableView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -6),

      emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
      emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
      emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),

      footerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      footerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      footerLabel.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -6),
    ])
  }

  // MARK: - 刷新

  func reload(items: [ClipboardHistoryItem], hasFullAccess: Bool) {
    self.items = items
    self.hasFullAccess = hasFullAccess

    tableView.reloadData()
    updateEmptyState()

    if !items.isEmpty {
      tableView.layoutIfNeeded()
      tableView.setContentOffset(.zero, animated: false)
    }
  }

  private func updateEmptyState() {
    let isEmpty = items.isEmpty
    tableView.isHidden = isEmpty
    emptyLabel.isHidden = !isEmpty

    if isEmpty {
      emptyLabel.text = hasFullAccess
        ? "暂无历史"
        : "需要开启完全访问才能记录剪贴板"
    } else {
      emptyLabel.text = nil
    }
  }

  // MARK: - UITableViewDataSource

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    items.count
  }

  func tableView(
    _ tableView: UITableView,
    cellForRowAt indexPath: IndexPath
  ) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(
      withIdentifier: Self.cellIdentifier,
      for: indexPath
    )

    guard indexPath.row < items.count else { return cell }

    let item = items[indexPath.row]
    var content = cell.defaultContentConfiguration()
    content.text = Self.displayText(for: item.text)
    content.textProperties.font = .systemFont(ofSize: 15)
    content.textProperties.color = .label
    content.textProperties.numberOfLines = 1
    content.textProperties.lineBreakMode = .byTruncatingTail
    cell.contentConfiguration = content
    cell.selectionStyle = .default
    return cell
  }

  // MARK: - UITableViewDelegate

  func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
    44
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard indexPath.row < items.count else { return }
    onSelect?(items[indexPath.row])
  }

  func tableView(
    _ tableView: UITableView,
    trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    let deleteAction = UIContextualAction(style: .destructive, title: "删除") {
      [weak self] _, _, completion in
      guard let self else {
        completion(false)
        return
      }

      // 采用「先本地移除该行再回调 onDelete」：
      // 先保证表格行数与本地数据源一致，随后监督者 reload 会用 Store 数据覆盖。
      self.deleteRowAndNotify(at: indexPath)
      completion(true)
    }
    deleteAction.backgroundColor = .systemRed

    let configuration = UISwipeActionsConfiguration(actions: [deleteAction])
    configuration.performsFirstActionWithFullSwipe = false
    return configuration
  }

  // MARK: - 删除

  private func deleteRowAndNotify(at indexPath: IndexPath) {
    guard indexPath.row < items.count else { return }

    let item = items.remove(at: indexPath.row)
    if !tableView.isHidden {
      tableView.deleteRows(at: [indexPath], with: .automatic)
    }
    updateEmptyState()
    onDelete?(item)
  }

  // MARK: - 文本展示

  private static func displayText(for text: String) -> String {
    var result = text.replacingOccurrences(of: "\r\n", with: "\n")
    result = result.replacingOccurrences(of: "\r", with: "\n")
    result = result.replacingOccurrences(of: "\n", with: "⏎")
    result = result.replacingOccurrences(of: "\t", with: " ")
    return result
  }

  // MARK: - 事件

  @objc private func doneTapped() {
    onClose?()
  }
}