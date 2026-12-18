//
//  DictUpdateService.swift
//  HamsteriOS
//
//  词库更新服务（3.2.15 正式实现，取代原占位存根）。
//
//  皇上定调：
//  - 下载链接绝不写在代码里：App 不带任何默认地址，清单地址由用户
//    在设置页自己填入（存 App Group 共享记号区）；不填则功能休眠、
//    零网络调用。本文件没有任何 URL 常量。
//    （历史注记：原存根里曾写定一个清单地址常量，因本仓库公开且已
//    进 git 历史，该地址视为已泄露、永久作废，永不得用作真实词库
//    清单地址；此处删除常量只是止损。详见 FIX-REPORT v7 一节。）
//  - 联网只在主 App、只手动触发：本服务只有设置页按钮一条调用链，
//    无自动检查、无后台轮询；键盘扩展不链接本包（3.2.43 起键盘扩展另有 AI 润色联网出口）。
//  - 流程：拉清单 → 比版本 → 下载 → SHA-256 校验 → 解包进组内
//    词库包区 → 走既有部署链（deployment() 末尾会把词库包盖回组内
//    build）→ 成功后才更新版本记录。全程失败可恢复：哈希不符直接
//    丢弃；部署失败回滚到旧词库包；不留半成品。
//

import Foundation
import HamsterKit

/// URLSession 传输实现（只存在于主 App 侧；键盘扩展不链接本包）。
public final class URLSessionDictUpdateTransport: DictUpdateTransport {
  private let session: URLSession

  public init(session: URLSession = .shared) {
    self.session = session
  }

  public func fetchData(from url: URL) async throws -> Data {
    // 3.2.18: 清单请求必须绕过设备本地 URLCache。实证：清单响应带了
    // CDN 给的长 max-age，URLCache 咬住旧清单后，点「检查更新」时
    // 服务器 access log 无请求到达，App 拿缓存里的旧清单比对、误判
    // 已是最新。故只在这一发请求上显式设 reloadIgnoringLocalCacheData
    // （请求级，不动 session 的全局配置）；词库包下载 downloadFile
    // 保持默认策略不变。CI 有源码级断言把住本行（恰好出现一次）。
    var request = URLRequest(url: url)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let (data, response) = try await session.data(for: request)
    try Self.requireSuccess(response)
    return data
  }

  public func downloadFile(from url: URL) async throws -> URL {
    let (tempURL, response) = try await session.download(from: url)
    do {
      try Self.requireSuccess(response)
    } catch {
      try? FileManager.default.removeItem(at: tempURL)
      throw error
    }
    // 挪到自己的临时文件名，归引擎所有（引擎用完即删）
    let dst = FileManager.default.temporaryDirectory
      .appendingPathComponent("HamsterDictPack-\(UUID().uuidString).zip")
    try FileManager.default.moveItem(at: tempURL, to: dst)
    return dst
  }

  private static func requireSuccess(_ response: URLResponse) throws {
    guard let http = response as? HTTPURLResponse else {
      throw DictUpdateError.transportFailed("服务器无响应")
    }
    guard (200 ..< 300).contains(http.statusCode) else {
      throw DictUpdateError.transportFailed("HTTP \(http.statusCode)")
    }
  }
}

/// 词库更新的阶段（设置页状态行按此展示）
public enum DictUpdatePhase: Equatable {
  case idle
  case checking
  case upToDate(currentVersion: String?)
  case updateAvailable(version: String)
  case downloading
  case verifying
  case deploying
  case done(version: String)
  case failed(message: String)
}

/// 词库更新编排服务：引擎（HamsterKit）+ 安装器 + 既有部署链。
/// deploy 闭包由调用方注入（主 App 传 RimeContext.deployment），
/// 使服务本身不依赖 UI 与具体部署入口。
public final class DictUpdateService {
  public static let shared = DictUpdateService()

  private let engine: DictUpdateEngine

  public init(transport: DictUpdateTransport = URLSessionDictUpdateTransport()) {
    self.engine = DictUpdateEngine(transport: transport)
  }

  /// 手动触发一次完整更新。阶段变化经 onPhase 回报（在任意线程回调，
  /// UI 侧需自行切主线程）。失败统一走 .failed，不抛错。
  public func runManualUpdate(
    onPhase: @escaping (DictUpdatePhase) -> Void,
    deploy: () async throws -> Void
  ) async {
    onPhase(.checking)
    do {
      let outcome = try await engine.checkForUpdate()
      switch outcome {
      case .upToDate(let current):
        onPhase(.upToDate(currentVersion: current))

      case .updateAvailable(let candidate):
        onPhase(.updateAvailable(version: candidate.manifest.version))
        onPhase(.downloading)
        let packFile = try await engine.downloadPack(candidate)
        defer { try? FileManager.default.removeItem(at: packFile) }

        onPhase(.verifying)
        let staging = try engine.verifyAndStage(packFile: packFile, manifest: candidate.manifest)
        defer { try? FileManager.default.removeItem(at: staging) }

        onPhase(.deploying)
        do {
          try FileManager.installDictPack(
            stagingDir: staging,
            version: candidate.manifest.version,
            sha256: candidate.manifest.pack.sha256
          )
          try await deploy()
        } catch {
          // 部署失败：词库包回滚到旧版（overlay 一并恢复），版本记录不动
          FileManager.rollbackDictPack()
          throw DictUpdateError.installFailed(error.localizedDescription)
        }
        DictUpdateStore.recordInstalled(
          version: candidate.manifest.version,
          sha256: candidate.manifest.pack.sha256
        )
        FileManager.confirmDictPackInstall()
        onPhase(.done(version: candidate.manifest.version))
      }
    } catch let error as DictUpdateError {
      onPhase(.failed(message: error.localizedDescription))
    } catch {
      onPhase(.failed(message: error.localizedDescription))
    }
  }
}
