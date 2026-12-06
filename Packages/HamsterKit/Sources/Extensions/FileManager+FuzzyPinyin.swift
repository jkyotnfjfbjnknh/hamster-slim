import Foundation
import os

/// 模糊拼音（3.2.5）。
///
/// 与整句语言模型同法：只改「主 App 沙盒里刚从安装包解压的」SharedSupport/rime_ice.schema.yaml，
/// 在 speller/algebra: 下面插入选中的 derive 规则（规则取自 rime_ice 方案注释里的那套模糊音），
/// 每次部署都会重新解压，所以取消勾选后再部署就是原样。
/// 不写、不覆盖用户的 rime_ice.custom.yaml；用户若在自定义文件里覆盖了 speller/algebra，以用户的为准。
public enum FuzzyPinyinOption: String, CaseIterable {
  case zzh = "z-zh"
  case cch = "c-ch"
  case ssh = "s-sh"
  case nl = "n-l"
  case fh = "f-h"
  case rl = "r-l"
  case gk = "g-k"
  case anang = "an-ang"
  case eneng = "en-eng"
  case ining = "in-ing"
  case ianiang = "ian-iang"
  case uanuang = "uan-uang"

  /// 界面显示（如「z=zh」）
  public var title: String {
    let parts = rawValue.split(separator: "-")
    return "\(parts[0])=\(parts[1])"
  }

  /// 是否声母类
  public var isInitial: Bool {
    switch self {
    case .zzh, .cch, .ssh, .nl, .fh, .rl, .gk: return true
    default: return false
    }
  }

  /// 双向 derive 规则（rime_ice 注释里的写法）
  public var algebraRules: [String] {
    switch self {
    case .zzh: return ["derive/^zh/z/", "derive/^z([^h])/zh$1/"]
    case .cch: return ["derive/^ch/c/", "derive/^c([^h])/ch$1/"]
    case .ssh: return ["derive/^sh/s/", "derive/^s([^h])/sh$1/"]
    case .nl: return ["derive/^l/n/", "derive/^n/l/"]
    case .fh: return ["derive/^f/h/", "derive/^h/f/"]
    case .rl: return ["derive/^l/r/", "derive/^r/l/"]
    case .gk: return ["derive/^g/k/", "derive/^k/g/"]
    case .anang: return ["derive/ang$/an/", "derive/an$/ang/"]
    case .eneng: return ["derive/eng$/en/", "derive/en$/eng/"]
    case .ining: return ["derive/in$/ing/", "derive/ing$/in/"]
    case .ianiang: return ["derive/ian$/iang/", "derive/iang$/ian/"]
    case .uanuang: return ["derive/uan$/uang/", "derive/uang$/uan/"]
    }
  }
}

public extension FileManager {
  private static let fuzzyMarker = "# hamster: 模糊拼音"

  /// 按选中的模糊音改主 App 沙盒 SharedSupport 下的 rime_ice.schema.yaml。
  /// 必须在 initSandboxSharedSupportDirectory(override: true) 之后、RIME 部署之前调用。
  static func applyFuzzyPinyinToSharedSupport(options: [String]?, sharedSupportDirectory: URL = sandboxSharedSupportDirectory) {
    let selected = FuzzyPinyinOption.allCases.filter { (options ?? []).contains($0.rawValue) }
    guard !selected.isEmpty else { return } // 没选：保持刚解压的原样
    let schemaURL = sharedSupportDirectory.appendingPathComponent("rime_ice.schema.yaml")
    guard let text = try? String(contentsOf: schemaURL, encoding: .utf8) else {
      Logger.statistics.error("fuzzy: rime_ice.schema.yaml not found")
      return
    }
    if text.contains(fuzzyMarker) { return }

    var lines = text.components(separatedBy: "\n")
    guard let spellerIndex = lines.firstIndex(where: { $0.hasPrefix("speller:") }) else {
      Logger.statistics.warning("fuzzy: speller section not found")
      return
    }
    var algebraIndex: Int?
    var i = spellerIndex + 1
    while i < lines.count {
      let line = lines[i]
      if !line.isEmpty, !line.hasPrefix(" "), !line.hasPrefix("#") { break } // 下一个顶层段
      if line.trimmingCharacters(in: .whitespaces).hasPrefix("algebra:") {
        algebraIndex = i
        break
      }
      i += 1
    }
    guard let algebraIndex else {
      Logger.statistics.warning("fuzzy: speller/algebra not found")
      return
    }
    // 取下一条规则的缩进（rime_ice 是 4 个空格）
    var indent = "    "
    if let next = lines[(algebraIndex + 1)...].first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") }) {
      indent = String(next.prefix(while: { $0 == " " }))
    }
    var insert = ["\(indent)\(fuzzyMarker)：\(selected.map(\.title).joined(separator: " "))"]
    for option in selected {
      for rule in option.algebraRules {
        insert.append("\(indent)- \(rule)")
      }
    }
    lines.insert(contentsOf: insert, at: algebraIndex + 1)
    do {
      try lines.joined(separator: "\n").write(to: schemaURL, atomically: true, encoding: .utf8)
      Logger.statistics.info("fuzzy: rime_ice.schema.yaml patched: \(selected.map(\.rawValue).joined(separator: ","))")
    } catch {
      Logger.statistics.error("fuzzy: write rime_ice.schema.yaml error: \(error.localizedDescription)")
    }
  }

  /// 删除目录（含子目录，如 sync/）下的 RIME 用户词库：*.userdb（LevelDB 目录）与 *.userdb.txt（快照）。
  /// 返回删除的条目数。调用前须确保 RIME 引擎已停止。
  @discardableResult
  static func removeRimeUserDictionaries(in directory: URL) -> Int {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: nil) else { return 0 }
    var targets: [URL] = []
    for case let url as URL in enumerator {
      let name = url.lastPathComponent
      if name.hasSuffix(".userdb") || name.hasSuffix(".userdb.txt") || name.hasSuffix(".userdb.kct") {
        targets.append(url)
        enumerator.skipDescendants()
      }
    }
    var count = 0
    for url in targets {
      do {
        try fm.removeItem(at: url)
        count += 1
      } catch {
        Logger.statistics.error("remove userdb error: \(url.lastPathComponent) \(error.localizedDescription)")
      }
    }
    Logger.statistics.info("removed \(count) userdb items in \(directory.lastPathComponent)")
    return count
  }
}
