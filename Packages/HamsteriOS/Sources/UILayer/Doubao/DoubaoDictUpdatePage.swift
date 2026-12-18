//
//  DoubaoDictUpdatePage.swift
//
//  词库更新页（3.2.15）：地址由用户自己填入并托管，App 不内置任何
//  下载地址；不填则功能休眠。联网只在此页手动点「检查更新」时发生，
//  且只发生在主 App（键盘扩展的 AI 润色联网另见 AI 润色页）。
//

import HamsterKit
import UIKit

final class DoubaoDictUpdateViewController: DoubaoFormViewController {
  private let viewModel = DictUpdateViewModel()
  private weak var addressField: UITextField?

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "词库更新"
    viewModel.onChange = { [weak self] in
      self?.reloadContent()
    }
  }

  override func buildContent() {
    addGroupTitle("词库清单地址")
    addCard([makeAddressRow()], spacingAfter: 8)
    addFootnote("地址由你自己托管、自己填写，App 不内置任何下载地址；只接受 https。不填地址时本功能完全休眠，不会发出任何网络请求。", spacingAfter: 12)
    addCard([
      DoubaoNavigationRow(title: "保存地址", showsChevron: false, titleColor: DoubaoTheme.accent) { [weak self] in
        self?.saveAddress()
      },
    ], spacingAfter: 24)

    addGroupTitle("词库")
    addCard([
      DoubaoNavigationRow(title: "当前词库版本", value: viewModel.currentVersionText, showsChevron: false, action: nil),
    ], spacingAfter: 12)
    addCard([
      DoubaoNavigationRow(
        title: viewModel.isBusy ? "处理中……" : "检查更新",
        showsChevron: false,
        titleColor: DoubaoTheme.accent,
        action: viewModel.isBusy ? nil : { [weak self] in self?.viewModel.checkForUpdates() }
      ),
    ], spacingAfter: 12)
    addCard([
      DoubaoCardText(viewModel.statusText, top: 14, bottom: 14),
    ], spacingAfter: 10)
    addFootnote("更新流程：拉清单比版本 → 下载词库包 → SHA-256 校验 → 部署。校验不过会直接丢弃，旧词库不受影响；部署失败会自动回滚到更新前的词库。")
  }

  // MARK: - 地址输入行

  private func makeAddressRow() -> UIView {
    let container = UIView()
    let field = UITextField()
    field.text = viewModel.addressDraft
    field.placeholder = "粘贴清单地址（须以 https 开头）"
    field.keyboardType = .URL
    field.autocapitalizationType = .none
    field.autocorrectionType = .no
    field.spellCheckingType = .no
    field.clearButtonMode = .whileEditing
    field.returnKeyType = .done
    field.font = UIFont.systemFont(ofSize: 15)
    field.textColor = DoubaoTheme.title
    field.delegate = self
    field.addTarget(self, action: #selector(addressChanged(_:)), for: .editingChanged)
    field.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(field)
    NSLayoutConstraint.activate([
      container.heightAnchor.constraint(equalToConstant: 54),
      field.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: DoubaoTheme.cardPadding),
      field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -DoubaoTheme.cardPadding),
      field.centerYAnchor.constraint(equalTo: container.centerYAnchor),
    ])
    addressField = field
    return container
  }

  @objc private func addressChanged(_ field: UITextField) {
    viewModel.addressDraft = field.text ?? ""
  }

  private func saveAddress() {
    addressField?.resignFirstResponder()
    if let message = viewModel.saveAddress() {
      let alert = UIAlertController(title: "地址无效", message: message, preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "好", style: .default))
      present(alert, animated: true)
    }
  }
}

extension DoubaoDictUpdateViewController: UITextFieldDelegate {
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    return true
  }
}
