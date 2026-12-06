//
//  DictUpdateViewModel.swift
//  HamsteriOS
//
//  词库更新页（仿豆包设置页）的状态持有者（3.2.15）。
//  页面每次状态变化整页重建（DoubaoFormViewController.reloadContent），
//  本类只管：地址草稿、保存校验、触发更新、把服务阶段翻成状态文案。
//

import Foundation
import HamsterKeyboardKit
import HamsterKit

final class DictUpdateViewModel {
  /// 状态变化通知（主线程回调，页面据此重建）
  var onChange: (() -> Void)?

  private let service = DictUpdateService()
  private(set) var phase: DictUpdatePhase = .idle
  private(set) var isBusy = false

  /// 地址输入框草稿（页面重建不丢字）
  var addressDraft: String = DictUpdateStore.manifestURLString ?? ""

  var hasAddress: Bool {
    !(DictUpdateStore.manifestURLString ?? "").isEmpty
  }

  /// 当前词库版本展示：装过下载词库显示其版本，否则显示内置基线
  /// 版本号（3.2.17 起内置只是核心词库，基线号低于任何正式词库包）
  var currentVersionText: String {
    DictUpdateStore.installedVersion ?? "\(DictUpdateStore.bundledDictVersion)（内置核心词库）"
  }

  var statusText: String {
    switch phase {
    case .idle:
      return hasAddress
        ? "点「检查更新」拉取你填入地址上的清单，比对版本后才会下载。"
        : "尚未填写清单地址，本功能休眠，不会发出任何网络请求。"
    case .checking:
      return "检查中……"
    case .upToDate(let current):
      return "已是最新（当前版本 \(current ?? "内置版本")）。"
    case .updateAvailable(let version):
      return "发现新版 \(version)，准备下载……"
    case .downloading:
      return "下载中……"
    case .verifying:
      return "校验中……"
    case .deploying:
      return "部署中……（约半分钟，请勿离开）"
    case .done(let version):
      return "更新完成，当前词库版本 \(version)。键盘下次弹出时生效。"
    case .failed(let message):
      return "失败：\(message)"
    }
  }

  /// 保存地址：先校验 https 合规才落盘。返回错误文案（nil = 成功）。
  func saveAddress() -> String? {
    let trimmed = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      DictUpdateStore.manifestURLString = nil
      addressDraft = ""
      phase = .idle
      onChange?()
      return nil
    }
    do {
      _ = try DictManifestValidation.validatedHTTPSURL(trimmed)
    } catch let error as DictUpdateError {
      return error.localizedDescription
    } catch {
      return error.localizedDescription
    }
    DictUpdateStore.manifestURLString = trimmed
    addressDraft = trimmed
    phase = .idle
    onChange?()
    return nil
  }

  /// 手动触发更新（按钮唯一入口；忙时忽略）
  func checkForUpdates() {
    guard !isBusy else { return }
    isBusy = true
    phase = .checking
    onChange?()
    Task { [weak self] in
      guard let self else { return }
      await service.runManualUpdate(onPhase: { [weak self] phase in
        DispatchQueue.main.async {
          self?.phase = phase
          self?.onChange?()
        }
      }, deploy: {
        // 与 RIME 页「重新部署」同一条部署链
        var configuration = HamsterAppDependencyContainer.shared.configuration
        try HamsterAppDependencyContainer.shared.rimeContext.deployment(configuration: &configuration)
        HamsterAppDependencyContainer.shared.configuration = configuration
      })
      await MainActor.run {
        self.isBusy = false
        self.onChange?()
      }
    }
  }
}
