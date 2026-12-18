//
//  DictManifest.swift
//  HamsterKit
//
//  词库更新清单（manifest）的数据模型、校验与版本比较（3.2.15）。
//
//  设计约束（皇上定调）：
//  - App 不内置任何词库下载地址。清单地址由用户自己托管、自己在
//    设置页填入；本文件只有格式定义与校验逻辑，没有任何 URL 常量。
//  - 本文件只依赖 Foundation，不碰网络（传输层见 DictUpdateTransport，
//    其 URLSession 实现只存在于主 App 的 HamsteriOS 包；键盘扩展不链接本包，3.2.43 起另有 AI 润色联网出口）。
//

import Foundation

/// 词库更新的资源上限（清单声明与实际传输都要受限，防止坏清单/坏包撑爆磁盘与内存）
public enum DictUpdateLimits {
  /// 清单 JSON 上限：1 MB
  public static let maxManifestBytes = 1 * 1024 * 1024
  /// 词库包（zip）上限：256 MB
  public static let maxPackBytes: Int64 = 256 * 1024 * 1024
  /// 词库包解压后总大小上限：1 GB
  public static let maxPackUncompressedBytes: Int64 = 1024 * 1024 * 1024
  /// 词库包条目数上限
  public static let maxPackEntries = 4096
}

/// 词库更新错误（文案直接给设置页状态行展示）
public enum DictUpdateError: Error, Equatable {
  /// 未填清单地址：功能休眠，不该发出任何请求
  case noAddress
  /// 地址无法解析或缺主机名
  case invalidAddress
  /// 地址不是 https
  case httpsRequired
  /// 清单超过大小上限
  case manifestTooLarge
  /// 清单内容不合格式
  case manifestInvalid(String)
  /// 词库包超过大小上限
  case packTooLarge(Int64)
  /// 词库包实际大小与清单声明不符
  case packSizeMismatch(expected: Int64, actual: Int64)
  /// 词库包 SHA-256 与清单声明不符
  case hashMismatch
  /// 词库包内容不合要求（非法路径、缺核心产物等）
  case packInvalid(String)
  /// 传输层失败（网络错误、HTTP 非 2xx 等）
  case transportFailed(String)
  /// 安装/部署失败
  case installFailed(String)
}

extension DictUpdateError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .noAddress:
      return "尚未填写词库清单地址"
    case .invalidAddress:
      return "清单地址无效，请检查后重新保存"
    case .httpsRequired:
      return "清单地址必须以 https 开头"
    case .manifestTooLarge:
      return "清单文件过大，已拒绝"
    case .manifestInvalid(let detail):
      return "清单格式不正确：\(detail)"
    case .packTooLarge(let size):
      return "词库包过大（\(size) 字节），已拒绝"
    case .packSizeMismatch(let expected, let actual):
      return "词库包大小与清单不符（声明 \(expected)，实际 \(actual)），已丢弃"
    case .hashMismatch:
      return "词库包校验失败（SHA-256 不符），已丢弃，旧词库不受影响"
    case .packInvalid(let detail):
      return "词库包不可用：\(detail)"
    case .transportFailed(let detail):
      return "下载失败：\(detail)"
    case .installFailed(let detail):
      return "安装失败：\(detail)"
    }
  }
}

/// 词库更新清单（format 1）。托管方用仓库内 ci_scripts/build-dict-pack.sh 生成。
///
/// JSON 形态：
/// ```json
/// {
///   "format": 1,
///   "version": "20261207.1",
///   "notes": "可选说明",
///   "pack": {
///     "url": "dict-pack-20261207.1.zip",
///     "sha256": "<64 位十六进制>",
///     "size": 12345678
///   }
/// }
/// ```
/// pack.url 允许相对清单地址（按清单所在目录解析），也允许绝对 https 地址。
public struct DictManifest: Codable, Equatable {
  public struct Pack: Codable, Equatable {
    public var url: String
    public var sha256: String
    public var size: Int64

    public init(url: String, sha256: String, size: Int64) {
      self.url = url
      self.sha256 = sha256
      self.size = size
    }
  }

  /// 清单格式版本，目前只认 1
  public var format: Int
  /// 词库版本：点分数字串（如 20261207.1），按段数值比较
  public var version: String
  /// 可选说明（展示用，不参与逻辑）
  public var notes: String?
  public var pack: Pack

  public init(format: Int, version: String, notes: String? = nil, pack: Pack) {
    self.format = format
    self.version = version
    self.notes = notes
    self.pack = pack
  }
}

/// 清单/地址/版本的纯校验逻辑（无副作用，可单测）
public enum DictManifestValidation {
  /// 解码并校验清单；任何不合规都抛 DictUpdateError.manifestInvalid
  public static func decodeAndValidate(_ data: Data) throws -> DictManifest {
    guard data.count <= DictUpdateLimits.maxManifestBytes else {
      throw DictUpdateError.manifestTooLarge
    }
    let manifest: DictManifest
    do {
      manifest = try JSONDecoder().decode(DictManifest.self, from: data)
    } catch {
      throw DictUpdateError.manifestInvalid("JSON 解析失败")
    }
    guard manifest.format == 1 else {
      throw DictUpdateError.manifestInvalid("不支持的 format：\(manifest.format)")
    }
    guard isValidVersion(manifest.version) else {
      throw DictUpdateError.manifestInvalid("version 不合规范：\(manifest.version)")
    }
    guard !manifest.pack.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw DictUpdateError.manifestInvalid("pack.url 为空")
    }
    let sha = manifest.pack.sha256.lowercased()
    guard sha.count == 64, sha.allSatisfy({ $0.isHexDigit }) else {
      throw DictUpdateError.manifestInvalid("pack.sha256 必须是 64 位十六进制")
    }
    guard manifest.pack.size > 0 else {
      throw DictUpdateError.manifestInvalid("pack.size 必须为正数")
    }
    guard manifest.pack.size <= DictUpdateLimits.maxPackBytes else {
      throw DictUpdateError.packTooLarge(manifest.pack.size)
    }
    return manifest
  }

  /// 版本串规范：点分段，每段非空且只含字母数字
  public static func isValidVersion(_ version: String) -> Bool {
    guard !version.isEmpty, version.count <= 64 else { return false }
    return version.split(separator: ".", omittingEmptySubsequences: false)
      .allSatisfy { segment in !segment.isEmpty && segment.allSatisfy { $0.isLetter || $0.isNumber } }
  }

  /// 点分版本比较：逐段比较，两段都是数字时按数值比，否则按字符串比；缺段按 0
  public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
    let a = lhs.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    let b = rhs.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    for index in 0 ..< max(a.count, b.count) {
      let x = index < a.count ? a[index] : "0"
      let y = index < b.count ? b[index] : "0"
      if let xi = Int(x), let yi = Int(y) {
        if xi != yi { return xi < yi ? .orderedAscending : .orderedDescending }
      } else if x != y {
        return x < y ? .orderedAscending : .orderedDescending
      }
    }
    return .orderedSame
  }

  /// remote 是否比 local 新；local 为 nil（从未装过下载词库）时恒为 true
  public static func isNewer(_ remote: String, than local: String?) -> Bool {
    guard let local else { return true }
    return compareVersions(remote, local) == .orderedDescending
  }

  /// 校验用户填入的地址：必须能解析、必须是 https、必须有主机名
  public static func validatedHTTPSURL(_ raw: String) throws -> URL {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
      throw DictUpdateError.invalidAddress
    }
    guard scheme == "https" else {
      throw DictUpdateError.httpsRequired
    }
    guard let host = url.host, !host.isEmpty else {
      throw DictUpdateError.invalidAddress
    }
    return url
  }

  /// 解析词库包地址：相对地址按清单所在目录解析；结果必须是 https
  public static func resolvePackURL(_ raw: String, relativeTo manifestURL: URL) throws -> URL {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let resolved = URL(string: trimmed, relativeTo: manifestURL)?.absoluteURL else {
      throw DictUpdateError.manifestInvalid("pack.url 无法解析")
    }
    guard resolved.scheme?.lowercased() == "https", let host = resolved.host, !host.isEmpty else {
      throw DictUpdateError.manifestInvalid("pack.url 必须是 https 地址")
    }
    return resolved
  }
}
