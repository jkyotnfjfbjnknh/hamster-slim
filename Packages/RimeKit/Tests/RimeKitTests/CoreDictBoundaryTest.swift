//
//  CoreDictBoundaryTest.swift
//
//  核心词库边界抽查（3.2.17 瘦身版）：出货包内只编核心子集
//  （8105 + base + others），腾讯大词库与扩展词库改走词库更新
//  通道下载。本测试用同一次 CI 构建产出的两套真实数据定界：
//  - 核心集（HAMSTER_PREBUILT_SHARED_DIR，出货 SharedSupport）：
//    一组日常高频整句逐句验首选；一组只有全量词库才有的低频词
//    验前 30 个候选内不存在；
//  - 全量集（HAMSTER_FULL_SHARED_DIR，--dict-profile full 另建）：
//    同一组低频词验在候选内，同一组日常句验首选不回归。
//  探针名单是按词库出处（低频词只存在于 ext/tencent 源文件）与
//  引擎实测共同定的；断言失败时把实测候选打进日志，边界以实测
//  为准修正名单，不许只报好消息。
//

import XCTest

@testable import RimeKit

final class CoreDictBoundaryTest: XCTestCase {
  /// 日常高频整句：输入整串拼音，首选候选应为整句。
  /// 覆盖问候、时间、地点、常用动词句等日常场景。
  private static let dailyProbes: [(input: String, expected: String)] = [
    ("nihao", "你好"),
    ("xiexie", "谢谢"),
    ("zaoshanghao", "早上好"),
    ("wanshanghao", "晚上好"),
    ("zaijian", "再见"),
    ("duibuqi", "对不起"),
    ("meiguanxi", "没关系"),
    ("huanyingguanglin", "欢迎光临"),
    ("shengrikuaile", "生日快乐"),
    ("jintiantianqihenhao", "今天天气很好"),
    ("xianzaijidian", "现在几点"),
    ("jintianxingqiji", "今天星期几"),
    ("womenquchifanba", "我们去吃饭吧"),
    ("woxiangqukandianying", "我想去看电影"),
    ("nizainali", "你在哪里"),
    ("tashiwopengyou", "他是我朋友"),
    ("wozaibeijinggongzuo", "我在北京工作"),
    ("zhegedongxiduoshaoqian", "这个东西多少钱"),
    ("mingtianjian", "明天见"),
    ("qinggeiwoyibeishui", "请给我一杯水"),
  ]

  /// 低频词：只存在于 ext / tencent 源词库（grep 出处核实），
  /// 核心集不应收录，全量集应收录。名单经本地 librime 引擎实测
  /// 定版：核心集下前 30 候选无此词、全量集下为首选。注意边界的
  /// 另一面——有些 ext/tencent 词条会被核心集的字词拼装出来
  /// （实测：铁门关、比特币矿机、贴片电感、汇率浮动在核心集下
  /// 拼装为首选），那类词不入名单；本名单验的是「词条在不在」。
  private static let lowFrequencyProbes: [(input: String, word: String)] = [
    ("masike", "马斯克"),               // ext：人名
    ("cichuanganqi", "磁传感器"),       // ext：技术词
    ("tanxuanshuomiao", "谈玄说妙"),    // ext：成语
    ("yuanxiaoxilehui", "元宵喜乐会"),  // ext：节目名
    ("kekedala", "可克达拉"),           // tencent：地名
    ("jingyazhizhuangji", "静压植桩机"), // tencent：工程机械
    ("daqinzhidao", "大秦直道"),        // tencent：古迹名
    ("zhanxianjian", "斩仙剑"),         // tencent：游戏词
  ]

  private var rootDir: URL!

  override func setUpWithError() throws {
    rootDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("CoreDictBoundaryTest-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    Rime.shared.shutdown()
    if let rootDir { try? FileManager.default.removeItem(at: rootDir) }
    rootDir = nil
  }

  private func startEngine(sharedDir: URL, tag: String) throws {
    let userDir = rootDir.appendingPathComponent("user-\(tag)")
    try FileManager.default.createDirectory(at: userDir, withIntermediateDirectories: true)
    let traits = Rime.createTraits(
      sharedSupportDir: sharedDir.path,
      userDataDir: userDir.path,
      prebuiltDataDir: sharedDir.appendingPathComponent("build").path
    )
    Rime.shared.start(traits)
    XCTAssertTrue(Rime.shared.setSchema("rime_ice"), "setSchema(rime_ice) failed for \(tag)")
  }

  private func candidates(_ input: String, count: Int = 200) -> [String] {
    Rime.shared.cleanComposition()
    for ch in input {
      XCTAssertTrue(Rime.shared.inputKey(String(ch)), "inputKey failed for \(ch)")
    }
    let all = Rime.shared.candidateListWithIndex(index: 0, andCount: count).map { $0.text }
    Rime.shared.cleanComposition()
    return all
  }

  private func envDir(_ key: String) throws -> URL {
    let env = ProcessInfo.processInfo.environment[key]
    try XCTSkipUnless(env != nil && !(env!.isEmpty), "\(key) not set; boundary check skipped")
    return URL(fileURLWithPath: env!)
  }

  /// 核心集：日常高频整句逐句出正确首选
  func testCoreDictDailySentences() throws {
    let shared = try envDir("HAMSTER_PREBUILT_SHARED_DIR")
    try startEngine(sharedDir: shared, tag: "core-daily")
    var failures: [String] = []
    for probe in Self.dailyProbes {
      let all = candidates(probe.input)
      NSLog("%@", "CORE-DAILY input=\(probe.input) first=\(all.first ?? "<none>") expected=\(probe.expected)")
      if all.first != probe.expected { failures.append("\(probe.input): got \(all.first ?? "<none>"), want \(probe.expected)") }
    }
    XCTAssertTrue(failures.isEmpty, "core dict daily-sentence failures: \(failures.joined(separator: "; "))")
    Rime.shared.shutdown()
  }

  /// 核心集：低频词在前 30 个候选内不存在（核心集边界的下界）
  func testCoreDictLowFrequencyAbsent() throws {
    let shared = try envDir("HAMSTER_PREBUILT_SHARED_DIR")
    try startEngine(sharedDir: shared, tag: "core-lowfreq")
    var failures: [String] = []
    for probe in Self.lowFrequencyProbes {
      let all = candidates(probe.input, count: 30)
      NSLog("%@", "CORE-LOWFREQ input=\(probe.input) word=\(probe.word) present=\(all.contains(probe.word)) head=\(all.prefix(8).joined(separator: " | "))")
      if all.contains(probe.word) { failures.append("\(probe.word) unexpectedly in core top-30 for \(probe.input)") }
    }
    XCTAssertTrue(failures.isEmpty, "core dict low-frequency leaks: \(failures.joined(separator: "; "))")
    Rime.shared.shutdown()
  }

  /// 全量集：低频词应在候选内，日常句首选不回归（核心集边界的上界）
  func testFullDictCoverage() throws {
    let shared = try envDir("HAMSTER_FULL_SHARED_DIR")
    try startEngine(sharedDir: shared, tag: "full")
    var failures: [String] = []
    for probe in Self.lowFrequencyProbes {
      let all = candidates(probe.input, count: 30)
      NSLog("%@", "FULL-LOWFREQ input=\(probe.input) word=\(probe.word) present=\(all.contains(probe.word)) head=\(all.prefix(8).joined(separator: " | "))")
      if !all.contains(probe.word) { failures.append("\(probe.word) missing from full top-30 for \(probe.input)") }
    }
    for probe in Self.dailyProbes {
      let all = candidates(probe.input)
      NSLog("%@", "FULL-DAILY input=\(probe.input) first=\(all.first ?? "<none>") expected=\(probe.expected)")
      if all.first != probe.expected { failures.append("full daily \(probe.input): got \(all.first ?? "<none>"), want \(probe.expected)") }
    }
    XCTAssertTrue(failures.isEmpty, "full dict coverage failures: \(failures.joined(separator: "; "))")
    Rime.shared.shutdown()
  }
}
