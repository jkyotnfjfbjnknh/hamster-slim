//
//  DictUpdateService.swift
//  HamsterSlim
//
//  词库在线更新的接口占位（本期只保留接口，不实现下载）。
//
//  后期接入方案（预留）：
//  - 甲骨文 o2 上以静态文件分发词库包：manifest.json（版本号 + 包 URL + SHA-256）
//    与词库 zip 包并列放在同一目录下；
//  - 主 App 启动/手动触发时拉 manifest，比对本地词库版本，有新版才下载 zip，
//    校验 SHA-256 后解压到沙盒 SharedSupport / userData 并触发 RIME 重新部署。
//
//  本文件当前不发起任何网络请求：checkForUpdates() 只返回 .notImplemented。
//

import Foundation

/// 词库更新检查结果（占位定义，后期扩展）
public enum DictUpdateCheckResult: Equatable {
  /// 功能尚未接入（当前占位实现固定返回此值）
  case notImplemented
  /// 已是最新版本（后期实现）
  case upToDate(localVersion: String)
  /// 有新版本可更新（后期实现）
  case updateAvailable(localVersion: String, remoteVersion: String)
}

/// 词库在线更新服务协议（占位接口，后期实现网络与部署逻辑）
public protocol DictUpdateServiceProtocol {
  /// 词库分发清单（manifest）的预留地址
  var manifestURL: URL { get }
  /// 当前本地词库版本标识（未知时为 nil）
  var localDictionaryVersion: String? { get }
  /// 检查更新（异步，后期实现为拉取 manifest 并比对版本）
  func checkForUpdates() async -> DictUpdateCheckResult
}

/// 词库在线更新服务（占位存根：不发网络请求、不改本地文件）
public final class DictUpdateService: DictUpdateServiceProtocol {
  public static let shared = DictUpdateService()

  /// 预留的词库分发清单地址（甲骨文 o2 静态分发，本期未上线，禁止直接请求）
  public let manifestURL = URL(string: "https://o2.side.nyc.mn/rime/manifest.json")!

  public private(set) var localDictionaryVersion: String?

  public init(localDictionaryVersion: String? = nil) {
    self.localDictionaryVersion = localDictionaryVersion
  }

  public func checkForUpdates() async -> DictUpdateCheckResult {
    // TODO(词库更新): 接入 o2 分发后在此拉取 manifestURL 并比对版本；
    // 当前占位实现不发起任何网络请求。
    return .notImplemented
  }
}
