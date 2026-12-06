//
//  DictUpdateStore.swift
//  HamsterKit
//
//  词库更新的持久化状态（3.2.15）：清单地址与已装词库版本都存
//  App Group 共享记号区（UserDefaults.hamster），主 App 写、
//  设置页读；组不可用时自动退回 App 自有 UserDefaults（既有行为）。
//  地址只来自用户在设置页的输入，本文件不含任何默认地址。
//

import Foundation

public enum DictUpdateStore {
  private static let manifestURLKey = "hamster.dictUpdate.manifestURL"
  private static let installedVersionKey = "hamster.dictUpdate.installedVersion"
  private static let installedSHA256Key = "hamster.dictUpdate.installedSHA256"
  private static let installedAtKey = "hamster.dictUpdate.installedAt"

  /// 用户填入的清单地址原文（未填为 nil）。写入空串等于清空（功能休眠）。
  public static var manifestURLString: String? {
    get { UserDefaults.hamster.string(forKey: manifestURLKey) }
    set {
      let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
      if let trimmed, !trimmed.isEmpty {
        UserDefaults.hamster.set(trimmed, forKey: manifestURLKey)
      } else {
        UserDefaults.hamster.removeObject(forKey: manifestURLKey)
      }
    }
  }

  /// 已校验的清单地址（https 合规才返回；未填或不合规为 nil）
  public static var manifestURL: URL? {
    guard let raw = manifestURLString, !raw.isEmpty else { return nil }
    return try? DictManifestValidation.validatedHTTPSURL(raw)
  }

  /// 内置词库（随包核心集）的版本基线（3.2.17 瘦身版起）。内置词库
  /// 只编核心子集、全量靠下载词库包补齐，故基线必须低于任何正式
  /// 词库包版本（首个正式包为 20261207.1），保证用户填入地址后
  /// 永远能被提示更新到全量包，而不是被判「已是最新」卡住。
  public static let bundledDictVersion = "20261207.0"

  /// 当前生效的词库版本：装过下载词库用其版本，否则为内置基线。
  /// 版本比较一律走这个值，不直接用 installedVersion（其 nil 只
  /// 表示「没装过下载词库」，不表示版本为零）。
  public static var currentDictVersion: String {
    installedVersion ?? bundledDictVersion
  }

  /// 当前已安装的下载词库版本。UserDefaults 没记录时回退到组内
  /// 词库包自带的 pack-info.json（防 UserDefaults 被清后版本失忆）；
  /// 从未装过下载词库时为 nil（此时显示为「内置版本」）。
  public static var installedVersion: String? {
    get { UserDefaults.hamster.string(forKey: installedVersionKey) ?? FileManager.dictUpdatePackInfo?.version }
    set {
      if let newValue {
        UserDefaults.hamster.set(newValue, forKey: installedVersionKey)
      } else {
        UserDefaults.hamster.removeObject(forKey: installedVersionKey)
      }
    }
  }

  /// 当前已安装词库包的 SHA-256
  public static var installedPackSHA256: String? {
    get { UserDefaults.hamster.string(forKey: installedSHA256Key) ?? FileManager.dictUpdatePackInfo?.sha256 }
    set {
      if let newValue {
        UserDefaults.hamster.set(newValue, forKey: installedSHA256Key)
      } else {
        UserDefaults.hamster.removeObject(forKey: installedSHA256Key)
      }
    }
  }

  /// 当前词库包的安装时间
  public static var installedAt: Date? {
    get { UserDefaults.hamster.object(forKey: installedAtKey) as? Date }
    set {
      if let newValue {
        UserDefaults.hamster.set(newValue, forKey: installedAtKey)
      } else {
        UserDefaults.hamster.removeObject(forKey: installedAtKey)
      }
    }
  }

  /// 安装成功后统一落记录
  public static func recordInstalled(version: String, sha256: String, at date: Date = Date()) {
    installedVersion = version
    installedPackSHA256 = sha256
    installedAt = date
  }
}
