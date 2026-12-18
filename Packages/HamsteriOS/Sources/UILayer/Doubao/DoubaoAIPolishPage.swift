//
//  DoubaoAIPolishPage.swift
//
//  3.2.43: AI 润色设置页。Workers 地址由用户自己填写并托管，App 不内置
//  任何地址；地址存 App Group 共享 UserDefaults，键盘九键 AI 键读取。
//  未填/非法地址时 AI 键保持灰色不可按。token 鉴权本版不开放设置，
//  但协议预留了存储键与请求头位置（见 AIPolishConfig）。
//

import HamsterKit
import UIKit

final class DoubaoAIPolishViewController: DoubaoFormViewController {
  private weak var addressField: UITextField?
  private var addressDraft = AIPolishConfig.workersURLString() ?? ""

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "AI 润色"
  }

  override func buildContent() {
    addGroupTitle("Workers 地址")
    addCard([makeAddressRow()], spacingAfter: 8)
    addFootnote("地址由你自己托管、自己填写，App 不内置任何地址；只接受 https。未填或地址非法时，键盘九宫格（液态玻璃风格）底行的 AI 键保持灰色不可按；留空后点「保存地址」即清除地址。", spacingAfter: 12)
    addCard([
      DoubaoNavigationRow(title: "保存地址", showsChevron: false, titleColor: DoubaoTheme.accent) { [weak self] in
        self?.saveAddress()
      },
    ], spacingAfter: 24)
    addFootnote("点键盘上的 AI 键时，会把光标前可见文本以 POST JSON 发到你填写的 Workers 地址；10 秒超时或请求失败会在键盘上给出可见提示。本版暂未提供 token 设置。", spacingAfter: 0)
  }

  private func makeAddressRow() -> UIView {
    let container = UIView()
    let field = UITextField()
    field.text = addressDraft
    field.placeholder = "粘贴 Workers 地址（须以 https 开头）"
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
    addressDraft = field.text ?? ""
  }

  private func saveAddress() {
    addressField?.resignFirstResponder()
    let trimmed = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      AIPolishConfig.setWorkersURLString(nil)
      addressDraft = ""
      return
    }
    do {
      _ = try AIPolishConfig.validatedWorkersURL(trimmed)
    } catch {
      let alert = UIAlertController(title: "地址无效", message: error.localizedDescription, preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "好", style: .default))
      present(alert, animated: true)
      return
    }
    AIPolishConfig.setWorkersURLString(trimmed)
    addressDraft = trimmed
  }
}

extension DoubaoAIPolishViewController: UITextFieldDelegate {
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    return true
  }
}
