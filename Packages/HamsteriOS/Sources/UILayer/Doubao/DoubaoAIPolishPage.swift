//
//  DoubaoAIPolishPage.swift
//
//  AI 润色设置页（3.2.43）：接口地址由用户自己填入，App 不内置任何
//  地址；只接受 https，留空清除。键盘只在用户点 AI 键时联网。
//

import HamsterKit
import UIKit

final class DoubaoAIPolishViewController: DoubaoFormViewController {
  private let viewModel = AIPolishViewModel()
  private weak var addressField: UITextField?

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "AI 润色"
    viewModel.onChange = { [weak self] in
      self?.reloadContent()
    }
  }

  override func buildContent() {
    addGroupTitle("接口地址")
    addCard([makeAddressRow()], spacingAfter: 8)
    addFootnote("地址由你自己托管、自己填写，App 不内置任何接口地址；只接受 https，留空即清除并关闭功能。不填地址时键盘上的 AI 键保持灰色，不会发出任何网络请求。", spacingAfter: 12)
    addCard([
      DoubaoNavigationRow(title: "保存地址", showsChevron: false, titleColor: DoubaoTheme.accent) { [weak self] in
        self?.saveAddress()
      },
    ], spacingAfter: 24)
    addFootnote("仅当你开启键盘「允许完全访问」、填入合法 https 地址且当前可见文本超过 10 个字时，键盘上的 AI 键才可用；点击后只在你设置的接口地址上润色当前文本。")
  }

  // MARK: - 地址输入行

  private func makeAddressRow() -> UIView {
    let container = UIView()
    let field = UITextField()
    field.text = viewModel.addressDraft
    field.placeholder = "粘贴接口地址（须以 https 开头）"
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

extension DoubaoAIPolishViewController: UITextFieldDelegate {
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    return true
  }
}
