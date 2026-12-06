//
//  DictUpdateEngine.swift
//  HamsterKit
//
//  词库更新流程引擎（3.2.15）：查清单 → 比版本 → 下载 → 验大小与
//  SHA-256 → 安全解压到临时 staging → 校验包布局。安装与部署由
//  调用方（主 App 服务）接 FileManager.installDictPack 与既有部署链
//  完成，本引擎不直接改组内数据，失败时组内旧词库原样不动。
//
//  传输层是协议（DictUpdateTransport）：生产实现（URLSession）只在
//  主 App 的 HamsteriOS 包里；本文件不引用任何网络 API，键盘扩展
//  链接本包也不会沾上网络符号。测试可注入 stub 传输层全程离线跑。
//

import CryptoKit
import Foundation
import ZIPFoundation

/// 词库更新传输层。约定：downloadFile 返回的临时文件归引擎所有，
/// 引擎用完即删（生产实现是 URLSession 下载的临时文件；测试 stub
/// 应先把夹具复制到临时目录再返回，不要返回夹具原件路径）。
public protocol DictUpdateTransport {
  /// 拉取清单数据
  func fetchData(from url: URL) async throws -> Data
  /// 下载词库包到临时文件
  func downloadFile(from url: URL) async throws -> URL
}

public final class DictUpdateEngine {
  private let transport: DictUpdateTransport

  public init(transport: DictUpdateTransport) {
    self.transport = transport
  }

  /// 一次检查命中的可更新候选（清单 + 已解析的词库包绝对地址）
  public struct Candidate: Equatable {
    public var manifest: DictManifest
    public var packURL: URL

    public init(manifest: DictManifest, packURL: URL) {
      self.manifest = manifest
      self.packURL = packURL
    }
  }

  public enum CheckOutcome: Equatable {
    /// 清单版本不高于已装版本（或清单与已装同版）：不下载
    case upToDate(currentVersion: String?)
    /// 有新版可更新
    case updateAvailable(Candidate)
  }

  /// 查清单并比版本。未填地址抛 .noAddress（功能休眠，传输层零调用）。
  public func checkForUpdate() async throws -> CheckOutcome {
    guard let raw = DictUpdateStore.manifestURLString, !raw.isEmpty else {
      throw DictUpdateError.noAddress
    }
    let manifestURL = try DictManifestValidation.validatedHTTPSURL(raw)
    let data: Data
    do {
      data = try await transport.fetchData(from: manifestURL)
    } catch let error as DictUpdateError {
      throw error
    } catch {
      throw DictUpdateError.transportFailed(error.localizedDescription)
    }
    let manifest = try DictManifestValidation.decodeAndValidate(data)
    let packURL = try DictManifestValidation.resolvePackURL(manifest.pack.url, relativeTo: manifestURL)
    // 与「当前生效版本」比：没装过下载词库时是内置基线（20261207.0），
    // 正式包（20261207.1 起）必然更新更高，不会被误判已是最新。
    let current = DictUpdateStore.currentDictVersion
    guard DictManifestValidation.isNewer(manifest.version, than: current) else {
      return .upToDate(currentVersion: current)
    }
    return .updateAvailable(Candidate(manifest: manifest, packURL: packURL))
  }

  /// 下载词库包到临时文件（归调用方所有，用完删除）。
  /// 下载后立即核对大小：超上限或与清单声明不符都丢弃并报错。
  public func downloadPack(_ candidate: Candidate) async throws -> URL {
    let fileURL: URL
    do {
      fileURL = try await transport.downloadFile(from: candidate.packURL)
    } catch let error as DictUpdateError {
      throw error
    } catch {
      throw DictUpdateError.transportFailed(error.localizedDescription)
    }
    let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber
    let actual = size?.int64Value ?? -1
    guard actual >= 0, actual <= DictUpdateLimits.maxPackBytes else {
      try? FileManager.default.removeItem(at: fileURL)
      throw DictUpdateError.packTooLarge(actual)
    }
    guard actual == candidate.manifest.pack.size else {
      try? FileManager.default.removeItem(at: fileURL)
      throw DictUpdateError.packSizeMismatch(expected: candidate.manifest.pack.size, actual: actual)
    }
    return fileURL
  }

  /// 校验已下载词库包（SHA-256）并安全解压到 staging 临时目录。
  /// 哈希不符直接抛错，staging 不落任何东西；解压逐条校验路径、
  /// 条目数与解压总大小，防 zip slip 与解压炸弹。成功返回 staging
  /// 目录（内含 build/），调用方负责安装或删除。
  public func verifyAndStage(packFile: URL, manifest: DictManifest) throws -> URL {
    let digest = try Self.sha256Hex(of: packFile)
    guard digest == manifest.pack.sha256.lowercased() else {
      throw DictUpdateError.hashMismatch
    }
    let fm = FileManager.default
    let staging = fm.temporaryDirectory
      .appendingPathComponent("HamsterDictUpdate-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    do {
      try Self.extractPack(at: packFile, to: staging)
      guard FileManager.dictPackBuildIsValid(staging.appendingPathComponent("build", isDirectory: true)) else {
        throw DictUpdateError.packInvalid("缺少核心产物（build/rime_ice.table.bin 等）")
      }
    } catch {
      try? fm.removeItem(at: staging)
      throw error
    }
    return staging
  }

  /// 流式 SHA-256（1 MB 分块，不整包读内存）
  public static func sha256Hex(of fileURL: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: fileURL)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
      let chunk = try handle.read(upToCount: 1 << 20)
      guard let chunk, !chunk.isEmpty else { break }
      hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// 安全解压：先逐条校验（路径不许绝对/不许 ..、不许符号链接、
  /// 条目数与解压总大小受限），再逐条 extract 到 staging 内。
  private static func extractPack(at zipURL: URL, to dst: URL) throws {
    guard let archive = Archive(url: zipURL, accessMode: .read) else {
      throw DictUpdateError.packInvalid("不是有效的 zip 文件")
    }
    var total: Int64 = 0
    var count = 0
    for entry in archive {
      count += 1
      guard count <= DictUpdateLimits.maxPackEntries else {
        throw DictUpdateError.packInvalid("条目过多")
      }
      let path = entry.path
      guard !path.hasPrefix("/"),
            !path.split(separator: "/").contains("..") else {
        throw DictUpdateError.packInvalid("包含非法路径：\(path)")
      }
      guard entry.type != .symlink else {
        throw DictUpdateError.packInvalid("包含符号链接：\(path)")
      }
      total += Int64(entry.uncompressedSize)
      guard total <= DictUpdateLimits.maxPackUncompressedBytes else {
        throw DictUpdateError.packInvalid("解压后总大小超限")
      }
    }
    let fm = FileManager.default
    for entry in archive {
      let destination = dst.appendingPathComponent(entry.path)
      if entry.type == .directory {
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        continue
      }
      try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      if fm.fileExists(atPath: destination.path) {
        try fm.removeItem(at: destination)
      }
      _ = try archive.extract(entry, to: destination)
    }
  }
}
