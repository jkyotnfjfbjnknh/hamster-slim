import Foundation
import os

/// 整句语言模型（万象 LTS 简体语法模型 wanxiang-lts-zh-hans.gram，作者 amzxyz，CC BY 4.0）。
///
/// - 模型文件只随键盘扩展打包（HamsterKeyboard.appex/wanxiang-lts-zh-hans.gram，CI 打包前放入），
///   只读、由 librime-octagram 内存映射（mmap）加载，不拷贝、不联网。
/// - 键盘每次启动 RIME 前，在自己的 user_data_dir 放一个指向包内模型的符号链接
///   （librime 的资源解析：user_data_dir → shared_data_dir），App 更新后包路径变了也会重建。
/// - 开关只改「主 App 沙盒里刚从安装包解压的」SharedSupport/rime_ice.schema.yaml
///   （每次部署都会重新解压，所以关掉后再部署就是原样），不写、不覆盖用户的
///   rime_ice.custom.yaml 等任何自定义文件；用户自己的 custom 补丁仍然在其后生效、优先级更高。
public extension FileManager {
  /// 模型名（schema 里 grammar/language 的值，也是 .gram 文件名去掉扩展名）
  static let grammarModelName = "wanxiang-lts-zh-hans"

  /// 写进 schema 的标记，用来判断是否已经加过
  private static let grammarMarker = "# hamster: 整句语言模型"

  /// 键盘扩展包里自带的模型文件（仅键盘扩展进程里能找到）
  static var bundledGrammarModelURL: URL? {
    Bundle.main.url(forResource: grammarModelName, withExtension: "gram")
  }

  /// 按开关修改主 App 沙盒 SharedSupport 下的 rime_ice.schema.yaml。
  /// 必须在 initSandboxSharedSupportDirectory(override: true) 之后、RIME 部署之前调用。
  /// 参数取自雾凇拼音（rime_ice）文档推荐的万象语法模型配置。
  static func applyGrammarModelToSharedSupport(enabled: Bool, sharedSupportDirectory: URL = sandboxSharedSupportDirectory) {
    guard enabled else { return } // 关：保持刚解压的原样
    let schemaURL = sharedSupportDirectory.appendingPathComponent("rime_ice.schema.yaml")
    guard let text = try? String(contentsOf: schemaURL, encoding: .utf8) else {
      Logger.statistics.error("grammar: rime_ice.schema.yaml not found")
      return
    }
    if text.contains(grammarMarker) { return }

    var lines = text.components(separatedBy: "\n")
    // translator 段：关闭上下文联想候选（与语法模型同用时雾凇推荐 false），同音候选上限 8
    if let idx = lines.firstIndex(where: { $0.hasPrefix("translator:") }) {
      let block = lines[(idx + 1)...].prefix(while: { $0.isEmpty || $0.hasPrefix(" ") || $0.hasPrefix("#") })
      var insert: [String] = []
      if !block.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("contextual_suggestions:") }) {
        insert.append("  contextual_suggestions: false  \(grammarMarker)")
      }
      if !block.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("max_homophones:") }) {
        insert.append("  max_homophones: 8")
      }
      lines.insert(contentsOf: insert, at: idx + 1)
    } else {
      Logger.statistics.warning("grammar: translator section not found in rime_ice.schema.yaml")
    }

    if !lines.contains(where: { $0.hasPrefix("grammar:") }) {
      lines.append(contentsOf: [
        "",
        grammarMarker + "（万象 LTS 简体语法模型，作者 amzxyz，CC BY 4.0）",
        "grammar:",
        "  language: \(grammarModelName)",
        "  collocation_max_length: 6",
        "  collocation_min_length: 3",
        "  collocation_penalty: -14",
        "  non_collocation_penalty: -6",
        "  weak_collocation_penalty: -100",
        "  rear_penalty: -20",
        "",
      ])
    } else {
      Logger.statistics.warning("grammar: rime_ice.schema.yaml already has a grammar section, leaving it")
    }

    do {
      try lines.joined(separator: "\n").write(to: schemaURL, atomically: true, encoding: .utf8)
      Logger.statistics.info("grammar: rime_ice.schema.yaml patched with \(grammarModelName)")
    } catch {
      Logger.statistics.error("grammar: write rime_ice.schema.yaml error: \(error.localizedDescription)")
    }
  }

  /// 键盘扩展：在 RIME 的 user_data_dir 里放一个指向包内模型的符号链接（只读、mmap，不复制 382 MB）。
  /// 包里没有模型（例如主 App 进程）时什么都不做；已有正确链接就跳过。
  static func linkBundledGrammarModel(into userDataDirectory: URL) {
    guard let target = bundledGrammarModelURL else { return }
    let fm = FileManager.default
    let link = userDataDirectory.appendingPathComponent("\(grammarModelName).gram")
    if let existing = try? fm.destinationOfSymbolicLink(atPath: link.path), existing == target.path {
      return
    }
    do {
      if (try? fm.attributesOfItem(atPath: link.path)) != nil {
        try fm.removeItem(at: link)
      }
      try fm.createDirectory(at: userDataDirectory, withIntermediateDirectories: true)
      try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target.path)
      Logger.statistics.info("grammar: linked \(link.lastPathComponent)")
    } catch {
      Logger.statistics.error("grammar: link model error: \(error.localizedDescription)")
    }
  }
}
