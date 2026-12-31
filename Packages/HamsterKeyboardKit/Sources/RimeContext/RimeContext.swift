//
//  RimeContext.swift
//
//
//  Created by morse on 2023/6/30.
//

import Combine
import Foundation
import HamsterKit
import OSLog
import RimeKit

/// RIME 运行时上下文
public class RimeContext {
  /// 最大候选词数量
  public private(set) lazy var maximumNumberOfCandidateWords: Int = 100

  /// 是否使用 IRimeContext 中分页信息
  public private(set) lazy var useContextPaging = false

  /// rime 输入方案列表
  public private(set) lazy var schemas: [RimeSchema] = UserDefaults.hamster.schemas {
    didSet {
      UserDefaults.hamster.schemas = self.schemas
    }
  }

  /// rime 用户选择方案列表
  public lazy var selectSchemas: [RimeSchema] = UserDefaults.hamster.selectSchemas {
    didSet {
      UserDefaults.hamster.selectSchemas = self.selectSchemas.sorted()
    }
  }

  /// 当前输入方案
  public lazy var currentSchema: RimeSchema? = UserDefaults.hamster.currentSchema {
    didSet {
      // 注意：如果没有完全访问权限，UserDefaults.hamster 会保存失败
      UserDefaults.hamster.currentSchema = currentSchema
    }
  }

  /// 上次使用输入方案
  public lazy var latestSchema: RimeSchema? = UserDefaults.hamster.latestSchema {
    didSet {
      UserDefaults.hamster.currentSchema = currentSchema
    }
  }

  /// 用户输入键值
  public var userInputKey: String = "" {
    didSet {
      userInputKeySubject.send(userInputKey)
    }
  }

  private let userInputKeySubject = PassthroughSubject<String, Never>()
  public var userInputKeyPublished: AnyPublisher<String, Never> {
    userInputKeySubject.eraseToAnyPublisher()
  }

  /// 待上屏文字
  public private(set) lazy var commitText: String = ""

  /// T9拼音，将用户T9拼音输入还原为正常的拼音
  @MainActor
  public var t9UserInputKey: String {
    var preview = rimeContext?.composition.preedit ?? ""
    if let highlightIndex = rimeContext?.menu.highlightedCandidateIndex,
       let candidates = rimeContext?.menu.candidates,
       highlightIndex < candidates.count
    {
      let candidate = candidates[Int(highlightIndex)]
      preview = preview.t9pinyinToPinyin(comment: candidate.comment ?? "")
    }
    return preview.replaceT9pinyin
  }

  /// rime option 选项对应的值的缓存
  private var optionValueCache: [String: [Bool: String]] = [:]

  /// 用户选择的候选拼音
  /// 注意：只保存最近一次选择的拼音和拼音开始位置及长度
  public lazy var selectCandidatePinyin: (String, Int, Int)? = nil

  /// 3.2.19 九键下文预测状态（逻辑在 RimeContext+Prediction.swift；
  /// 存储属性只能落在主类里）。predictionCandidates 非空表示候选栏
  /// 当前展示的是预测词而非 Rime 候选。
  public var predictionPredictorStorage: NextWordPredictor? = nil
  /// 3.2.23: 预测变化单独发版——工具栏候选栏的显隐原先只挂在
  /// userInputKey 的发布上，上屏路径恰好总伴随 userInputKey 变化才
  /// 没暴露；3.2.22 的播种不碰 userInputKey，预测算出来了工具栏
  /// 却不翻面。didSet 模式与 userInputKey 一致。
  public var predictionCandidates: [String] = [] {
    didSet {
      predictionCandidatesSubject.send(predictionCandidates)
    }
  }
  public var lastCommittedForPrediction: String? = nil
  /// 3.2.41: 最近一次播种/刷新的预测词尾（幂等保护；新输入、重置、退格时清空）。
  public var seededPredictionTail: String? = nil
  /// 3.2.54: 九键键位前缀学习候选（index 用负数编码，见 selectPrefixCandidate）。
  public var prefixCandidates: [String] = []
  /// 3.2.54: 组字期间捕获的九键键位串（只保留数字），上屏时用于记录完整键位。
  var lastT9InputKeys: String = ""
  /// 3.2.54: 前缀学习存储（懒建，见 t9PrefixLearningStore）。
  var t9PrefixLearningStoreStorage: T9PrefixLearningStore? = nil

  private let predictionCandidatesSubject = PassthroughSubject<[String], Never>()
  public var predictionCandidatesPublished: AnyPublisher<[String], Never> {
    predictionCandidatesSubject.eraseToAnyPublisher()
  }

  /// 3.2.7：当前键盘是否想用 t9（九宫格）方案；t9 方案此刻是否已选上。
  public var wantsT9Schema = false
  public internal(set) var t9SchemaActive = false

  /// 字母模式（中/英切换）。@Published 供空格键等视图实时跟随；其余 @Published 同样是 @MainActor。
  @MainActor @Published
  public var asciiMode: Bool = false

  /// 候选字
  @MainActor @Published
  public var suggestions: [CandidateSuggestion] = []

  @MainActor @Published
  public var rimeContext: IRimeContext? = nil

  /// rime option
  @MainActor @Published
  public var optionState: String? = nil

  /// 划动分页模式下，当前页码，从 0 开始
  public lazy var pageIndex: Int = 0

  /// 根据页码计算首个候选文字索引
  public var candidateIndex: Int {
    pageIndex * maximumNumberOfCandidateWords
  }

  /// switcher hotkeys
  /// 默认值为 F4，但 RIME 重新部署时会根据当前配置加载此值
  public lazy var hotKeys = UserDefaults.hamster.hotKeys {
    didSet {
      UserDefaults.hamster.hotKeys = hotKeys
    }
  }

  public init() {}

  func setMaximumNumberOfCandidateWords(_ count: Int) {
    self.maximumNumberOfCandidateWords = count
  }

  func setUseContextPaging(_ state: Bool) {
    self.useContextPaging = state
  }
}

// MARK: methods

public extension RimeContext {
  /// RIME Context 状态重置
  @MainActor
  func reset() {
    self.pageIndex = 0
    self.userInputKey = ""
    self.selectCandidatePinyin = nil
    self.predictionCandidates = []
    self.seededPredictionTail = nil
    self.prefixCandidates = []
    self.lastT9InputKeys = ""
    self.suggestions.removeAll(keepingCapacity: false)
    Rime.shared.cleanComposition()
  }

  func resetCommitText() {
    self.commitText = ""
  }

  /// 3.2.19: 预测词上屏发布（commitText 的 setter 只在本文件内可用，
  /// 供 RimeContext+Prediction 的 selectPrediction 调用）。
  /// 顺序与 syncContext 一致：先置 commitText，再发 userInputKey 事件。
  @MainActor
  func publishPredictionCommit(_ text: String) {
    self.commitText = text
    self.userInputKey = ""
  }

  /// 选择输入方案后重置当前输入方案
  /// 注意：仅限内部调用
  private func resetCurrentSchema() {
    // 默认当前方案为输入方案中的第一个输入方案
    // 注意：当前方案可能为空，所以不能用 contains() 判断
    let firstInputSchema = selectSchemas.first { self.currentSchema == $0 }
    if firstInputSchema == nil, !selectSchemas.isEmpty {
      self.currentSchema = selectSchemas[0]
    }
    Logger.statistics.debug("current schema: \(self.currentSchema?.schemaId ?? "") \(self.currentSchema?.schemaName ?? "")")
  }

  /// 选择输入方案后重置
  /// 注意：仅限内部调用
  private func resetLatestSchema() {
    // 默认最近一个输入方案为方案输入列表中的第二位
    let schemas = selectSchemas
      .filter { $0.schemaId != self.currentSchema?.schemaId }

    if self.latestSchema == nil, !schemas.isEmpty {
      self.latestSchema = schemas[0]
    } else if let latestSchema = self.latestSchema, !schemas.contains(latestSchema) {
      self.latestSchema = schemas.isEmpty ? nil : schemas[0]
    }
    Logger.statistics.debug("latest schema: \(self.latestSchema?.schemaId ?? "") \(self.latestSchema?.schemaName ?? "")")
  }

  func appendSelectSchema(_ schema: RimeSchema) {
    self.selectSchemas.append(schema)
    self.selectSchemas.sort()
    resetCurrentSchema()
    resetLatestSchema()
  }

  func removeSelectSchema(_ schema: RimeSchema) {
    self.selectSchemas.removeAll(where: { $0 == schema })
    self.selectSchemas.sort()
    resetCurrentSchema()
    resetLatestSchema()
  }

  func setCurrentSchema(_ schema: RimeSchema?) {
    self.latestSchema = self.currentSchema
    self.currentSchema = schema
  }

  @MainActor
  func setAsciiMode(_ model: Bool) {
    self.asciiMode = model
  }

  /// 应用 emoji 候选开关（RIME 运行时选项，须在选方案、session 建好之后调，
  /// 每次键盘出现时由 setupRIME() 重新应用，不用重新部署）。
  func setEmojiCandidateEnabled(_ enabled: Bool) {
    Rime.shared.setEmojiEnabled(enabled)
  }

  /// RIME 启动
  /// 注意：仅用于键盘扩展调用
  func start(hasFullAccess: Bool) async {
    Rime.shared.setNotificationDelegate(self)

    // App Group 不可用（侧载重签常见）：组同步是空转，主 App 部署好的产物
    // 到不了键盘，键盘沙盒里没有数据、引擎起不来。先把安装包内置数据
    // （含 CI 构建期预编译好的词库 .bin）在键盘沙盒里备齐
    // （见 prepareKeyboardLocalDataIfNeeded），随后的启动路径里组目录
    // 本就退回沙盒，traits 自然指向这份数据。
    // 注意：键盘进程内绝不跑 librime 维护部署——3.2.8 在扩展里全量编译
    // 三大词库，内存冲破扩展上限被 jetsam 反复杀死、iOS 回退系统键盘。
    // 组可用时完全不走这条路，原逻辑一字不动。
    if !AppGroupResolver.isAvailable {
      prepareKeyboardLocalDataIfNeeded()
    }

    // 无完全访问：组目录只读。先把主 App 在组里部署好的产物（Rime/build 等）
    // 同步到键盘自己的沙盒，再启动引擎；键盘里不触发部署，
    // 引擎要写的东西（用户词典、日志、user.yaml）全部走键盘沙盒。
    if !hasFullAccess {
      do {
        try FileManager.syncAppGroupRimeBuildToSandbox()
      } catch {
        Logger.statistics.error("rime keyboard sync prebuilt error: \(error.localizedDescription)")
      }
    }

    // 3.2.7：键盘沙盒是新的（新装 / 重签后键盘扩展换了沙盒）而组里有词库备份时，先把学到的词拷回来。
    // 引擎启动前文件最一致：顺手把词库备份到组里（需要完全访问；内容没变不拷）。
    if !hasFullAccess {
      FileManager.restoreKeyboardUserDictionariesIfNeeded()
      FileManager.backupKeyboardUserDictionariesToAppGroup()
    }

    // 整句语言模型：user_data_dir 里放指向键盘包内 .gram 的符号链接（只读 mmap，不复制）。
    FileManager.linkBundledGrammarModel(into: hasFullAccess ? FileManager.appGroupUserDataDirectoryURL : FileManager.sandboxUserDataDirectory)

    // 启动。prebuiltDataDir 的指向分两种情况：
    // - 组可用：指到组里主 App 部署好的 Rime/build（原逻辑）。
    // - 组不可用：组目录本就退回键盘沙盒，预编译 .bin 在沙盒
    //   SharedSupport/build 里（随 SharedSupport.zip 解压落地），指到那边；
    //   引擎按 staging -> prebuilt 回退直接加载，不触发任何编译。
    Rime.shared.start(Rime.createTraits(
      sharedSupportDir: FileManager.appGroupSharedSupportDirectoryURL.path,
      userDataDir: hasFullAccess ? FileManager.appGroupUserDataDirectoryURL.path : FileManager.sandboxUserDataDirectory.path,
      prebuiltDataDir: AppGroupResolver.isAvailable
        ? FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("build", isDirectory: true).path
        : FileManager.sandboxSharedSupportDirectory.appendingPathComponent("build", isDirectory: true).path
    ))

    // 设置初始输入方案
    let (schemaId, schemaOK) = setupRimeInputSchema()
    if !schemaOK {
      Logger.statistics.error("rime set schema failed, tried current schema and rime_ice")
    }
    Logger.statistics.info("rime keyboard started, schema: \(schemaId ?? "none")")

    // Switcher 热键：组可用时由主 App 部署写进组共享 UserDefaults，
    // 键盘直接读到；无组时那条路不存在、键盘进程内也不再跑部署，
    // 引擎起来后从运行中的引擎补读一次（读 switcher 配置，很轻）。
    if hotKeys.isEmpty {
      let keys = Rime.shared.getHotkeys()
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
      if !keys.isEmpty {
        self.hotKeys = keys
      }
    }

    // 默认中文模式
    Rime.shared.asciiMode(false)
    await setAsciiMode(Rime.shared.isAsciiMode())
  }

  /// RIME 关闭
  /// 注意：仅用于键盘扩展调用
  func shutdown() {
    Rime.shared.shutdown()
  }

  /// 部署时 schema_list 只留雾凇全拼 rime_ice；3.2.7 起再加上九宫格用的 t9（有这个方案文件时）。
  /// t9 必须在 schema_list 里才会被编译进 build，键盘才能切过去。
  static func deployedSchemaIds(available: [RimeSchema]) -> [String] {
    var ids = ["rime_ice"]
    if available.contains(where: { $0.schemaId == t9SchemaId }) { ids.append(t9SchemaId) }
    return ids
  }

  /// RIME 部署
  /// 注意：仅可用于主 App 调用
  func deployment(configuration: inout HamsterConfiguration) throws {
    // 先从当前安装包重新解压内置方案：沙盒里的 SharedSupport 只在首次运行解压，
    // 已装过的设备不刷新就一直用旧的 hamster.yaml，新版配置（划动符号、中/英键等）
    // 永远下发不下去。重置（restRime）本来就是这么做的，这里只刷新 SharedSupport，
    // 不动用户数据目录，学习数据和自定义方案不受影响。
    try FileManager.initSandboxSharedSupportDirectory(override: true)

    // 常用语：按组里 custom_phrases.json 重新生成 custom_phrase.txt，
    // 覆盖刚解压的内置文件，随后随部署同步到组里；键盘下次出现即生效。
    // 只写主 App 沙盒（SharedSupport 与 userData），不动键盘沙盒的 Rime/，词频不丢。
    try FileManager.regenerateCustomPhraseFile()

    // 整句语言模型（默认开）：只改刚解压的 SharedSupport/rime_ice.schema.yaml，
    // 不动用户的 rime_ice.custom.yaml 等自定义文件；关掉时保持原样。
    FileManager.applyGrammarModelToSharedSupport(enabled: configuration.rime?.enableGrammarModel ?? true)

    // 模糊拼音（3.2.5）：同样只改刚解压的 rime_ice.schema.yaml 的 speller/algebra。
    FileManager.applyFuzzyPinyinToSharedSupport(options: configuration.rime?.fuzzyPinyin)

    // 判断是否需要覆盖键盘词库文件，如果为否，则先copy键盘词库文件至应用目录
    if let overrideDictFiles = configuration.rime?.overrideDictFiles, overrideDictFiles == false {
      let regex = configuration.rime?.regexOnOverrideDictFiles ?? []
      do {
        try FileManager.copyAppGroupUserDict(regex)
      } catch {
        Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
        throw error
      }
    }

    // 检测文件目录是否存在不存在，新建
    try FileManager.createDirectory(override: false, dst: FileManager.sandboxSharedSupportDirectory)
    try FileManager.createDirectory(override: false, dst: FileManager.sandboxUserDataDirectory)

    if !isRunning {
      Rime.shared.start(Rime.createTraits(
        sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
        userDataDir: FileManager.sandboxUserDataDirectory.path
      ), maintenance: true, fullCheck: true)
    }
    // 此 API 根据用户配置的 scheme_list 参数获取列表，当方案不提供 schema_list 参数时，获取为空
    var schemas = Rime.shared.getSchemas().sorted()
    if schemas.isEmpty {
      // 检测 default.custom.yaml 文件是否存在，后面解析 schema_list 需要存在此文件
      let defaultCustomFilePath = FileManager.sandboxUserDataDefaultCustomYaml.path
      var createDefaultCustomFileHandle = false
      if !FileManager.default.fileExists(atPath: defaultCustomFilePath) {
        let handled = FileManager.default.createFile(atPath: defaultCustomFilePath, contents: nil)
        Logger.statistics.debug("create file \(defaultCustomFilePath), handled: \(handled)")
        createDefaultCustomFileHandle = handled
      }

      // 此 API 可获取全部方案列表，不经过 schema_list 参数
      schemas = Rime.shared.getAvailableRimeSchemas().sorted()
      // 只有新建 default.custom.yaml 文件才会写 schema_list 参数，方案如果已存在则不写，因为复写文件会导致文件中的注释信息丢失。
      if createDefaultCustomFileHandle {
        // 只保留雾凇全拼一个方案。以前这里写全部方案，
        // 后面取 schemas[0]（字母排序）就落到了 double_pinyin。
        let result = Rime.shared.selectRimeSchemas(Self.deployedSchemaIds(available: schemas))
        if !result {
          Logger.statistics.warning("rime set select rime schemas false")
        } else {
          // 写完 schema_list 参数后需要重新编译方案词库文件
          Rime.shared.shutdown()
          Rime.shared.start(Rime.createTraits(
            sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
            userDataDir: FileManager.sandboxUserDataDirectory.path
          ), maintenance: true, fullCheck: true)
          schemas = Rime.shared.getSchemas().sorted()
        }
      }
    }

    // 已部署过的设备：schema_list 里还留着双拼等方案时，把它收成仅 rime_ice。
    // 第一次部署分支里已经写过时，这里直接跳过，不再重复全量重编。
    let targetSchemaIds = Self.deployedSchemaIds(available: Rime.shared.getAvailableRimeSchemas())
    if schemas.map({ $0.schemaId }).sorted() != targetSchemaIds.sorted(),
       Rime.shared.getAvailableRimeSchemas().contains(where: { $0.schemaId == "rime_ice" }) {
      if Rime.shared.selectRimeSchemas(targetSchemaIds) {
        // 写完 schema_list 需要重新编译方案词库文件
        Rime.shared.shutdown()
        Rime.shared.start(Rime.createTraits(
          sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
          userDataDir: FileManager.sandboxUserDataDirectory.path
        ), maintenance: true, fullCheck: true)
        schemas = Rime.shared.getSchemas().sorted()
      } else {
        Logger.statistics.warning("rime set select rime schemas to rime_ice only false")
      }
    }

    // 提前在部署阶段加载 RimeSwitch hotKey, 此步骤放在键盘启动阶段会减慢启动速度
    // 加载Switcher切换键
    let hotKeys = Rime.shared.getHotkeys()
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    if !hotKeys.isEmpty {
      self.hotKeys = hotKeys
    }
    Logger.statistics.info("rime switcher hotkeys: \(hotKeys)")

    Rime.shared.shutdown()

    // 当用户选择输入方案如果不为空时，则取与输入方案列表的交集
    var selectSchemas = self.selectSchemas
    if !selectSchemas.isEmpty {
      // 取交集
      let intersection = Set(schemas).intersection(selectSchemas)
      if !intersection.isEmpty {
        selectSchemas = Array(intersection).sorted()
      } else {
        if !schemas.isEmpty {
          selectSchemas = [schemas[0]]
        }
      }
    } else {
      if !schemas.isEmpty {
        selectSchemas = [schemas[0]]
      }
    }

    self.schemas = schemas
    self.selectSchemas = selectSchemas
    resetCurrentSchema()
    resetLatestSchema()

    configuration = try HamsterConfigurationRepositories.shared.loadConfiguration()

    // 保存配置至 build/hamster.yaml
    // try? HamsterConfigurationRepositories.shared.saveToYAML(config: configuration, path: FileManager.hamsterConfigFileOnBuild)
//    try? HamsterConfigurationRepositories.shared.saveToJSON(
//      config: configuration,
//      path: FileManager.sandboxUserDataDirectory.appendingPathComponent("/build/hamster.json")
//    )
    try? HamsterConfigurationRepositories.shared.saveToPropertyList(
      config: configuration,
      path: FileManager.sandboxUserDataDirectory.appendingPathComponent("/build/hamster.plist")
    )

    // 将 Sandbox 目录下方案复制到AppGroup下
    try FileManager.syncSandboxSharedSupportDirectoryToAppGroup(override: true)
    try FileManager.syncSandboxUserDataDirectoryToAppGroup(override: true)
    // 预部署版词库表只在 SharedSupport/build 里、部署器不会写进用户 build，
    // 组模式键盘又只认组 Rime/build——把缺的产物补齐（见该函数头注）。
    try FileManager.completeAppGroupRimeBuildFromSharedSupport()
    // 词库更新（3.2.15）：上面的同步刚用安装包内置数据重刷了组目录，
    // 已下载的词库包要在此盖回去，否则重新部署会把更新冲回内置版。
    FileManager.applyInstalledDictPackOverlay()
  }

  /// 键盘本地数据准备：仅键盘扩展在 App Group 不可用时调用（见 start）。
  /// 把安装包内置数据备到键盘沙盒：解压两个 zip（词库源 + CI 构建期
  /// 预编译好的 build/*.bin），再从配置现生成一份 build/hamster.plist。
  /// 全程只有文件 IO 与 YAML/plist 处理，绝不在键盘进程里跑 librime
  /// 维护部署（3.2.8 的崩溃教训，见 FileManager+KeyboardLocalDeploy 头注）。
  /// 只在包内数据签名变化（覆盖安装新版）或沙盒里还没有备齐时才跑；
  /// 成功才记签名。失败记失败标记：同一份包内数据不再重试（避免坏包
  /// 让每次弹出都重复注定失败的流程），引擎随后照常尝试启动，
  /// 起不来也只是无候选直出，进程不崩。
  private func prepareKeyboardLocalDataIfNeeded() {
    guard !FileManager.keyboardLocalDeployIsCurrent else { return }
    guard !FileManager.keyboardLocalPrepareFailedForCurrentBundle else {
      Logger.statistics.error("rime keyboard local prepare: previously failed for this bundle, skipping until bundle changes")
      return
    }

    do {
      try FileManager.prepareKeyboardLocalRimeData()

      // 预编译产物必须随包到达（CI 用与 App 同版 librime 的 macOS 部署器
      // 在构建期编译）。包里没有 .bin 说明这是 source-only 构建：
      // 键盘进程内不做编译兜底，记失败标记后降级（引擎起不来、无候选）。
      guard FileManager.prebuiltBinariesPresent(inSharedSupportDir: FileManager.sandboxSharedSupportDirectory) else {
        FileManager.markKeyboardLocalPrepareFailed()
        Logger.statistics.error("rime keyboard local prepare: no prebuilt binaries bundled, in-extension deployment is disabled")
        return
      }

      // hamster.plist：组不可用时键盘的配置重读路径
      // （KeyboardContext.reloadHamsterConfiguration）读的是沙盒
      // Rime/build/hamster.plist，从刚解压的配置现生成一份。
      let configuration = (try? HamsterConfigurationRepositories.shared.loadConfiguration()) ?? HamsterConfiguration()
      let buildDir = FileManager.sandboxUserDataDirectory.appendingPathComponent("build", isDirectory: true)
      try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)
      try HamsterConfigurationRepositories.shared.saveToPropertyList(
        config: configuration,
        path: buildDir.appendingPathComponent("hamster.plist")
      )

      FileManager.clearKeyboardLocalPrepareFailure()
      FileManager.storeKeyboardLocalDeploySignature()
      Logger.statistics.info("rime keyboard local data prepared from bundled prebuilt data")
    } catch {
      FileManager.markKeyboardLocalPrepareFailed()
      Logger.statistics.error("rime keyboard local prepare error: \(error.localizedDescription)")
    }
  }


  /// RIME 重置
  /// 注意：仅可用于主 App 调用
  func restRime() throws {
    // 重置输入方案目录
    do {
      try FileManager.initSandboxSharedSupportDirectory(override: true)
      try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
    } catch {
      Logger.statistics.error("rime init file directory error: \(error.localizedDescription)")
      throw error
    }

    // 重置后常用语也要恢复：JSON 在组里没动，按它重新生成 custom_phrase.txt，
    // 否则重置完键盘里的常用语就没了（要用户再去保存一次才能回来）。
    try FileManager.regenerateCustomPhraseFile()

    // 重置后同样按「整句语言模型」开关处理（重置不清 UI 开关，读当前配置）
    let savedConfiguration = try? HamsterConfigurationRepositories.shared.loadConfiguration()
    let grammarEnabled = savedConfiguration?.rime?.enableGrammarModel ?? true
    FileManager.applyGrammarModelToSharedSupport(enabled: grammarEnabled)
    FileManager.applyFuzzyPinyinToSharedSupport(options: savedConfiguration?.rime?.fuzzyPinyin)

    Rime.shared.shutdown()
    Rime.shared.start(Rime.createTraits(
      sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
      userDataDir: FileManager.sandboxUserDataDirectory.path
    ), maintenance: true, fullCheck: true)

    let schemas = Rime.shared.getSchemas().sorted()

    Rime.shared.shutdown()

    // 当用户选择输入方案如果不为空时，则取与输入方案列表的交集
    var selectSchemas = self.selectSchemas
    if !selectSchemas.isEmpty {
      // 取交集
      let intersection = Set(schemas).intersection(selectSchemas)
      if !intersection.isEmpty {
        selectSchemas = Array(intersection).sorted()
      } else {
        if !schemas.isEmpty {
          selectSchemas = [schemas[0]]
        }
      }
    } else {
      if !schemas.isEmpty {
        selectSchemas = [schemas[0]]
      }
    }

    /// 切换 Main 线程 修改 @MainActor 标记的属性值
    if !schemas.isEmpty {
      self.schemas = schemas
      self.selectSchemas = selectSchemas
      resetCurrentSchema()
      resetLatestSchema()
    }

    // 部署后将方案copy至AppGroup下供keyboard使用
    try FileManager.syncSandboxSharedSupportDirectoryToAppGroup(override: true)
    try FileManager.syncSandboxUserDataDirectoryToAppGroup(override: true)
    // 同 deployment()：补齐组 Rime/build 缺的预部署词库表。
    try FileManager.completeAppGroupRimeBuildFromSharedSupport()
    // 同 deployment()：已下载的词库包盖回去，重置不冲掉词库更新。
    FileManager.applyInstalledDictPackOverlay()
  }

  var isRunning: Bool {
    Rime.shared.isRunning()
  }
}

// MARK: - RIME 引擎相关操作

public extension RimeContext {
  /// 设置用户输入方案
  /// 候选顺序：当前方案 → 雾凇全拼 rime_ice → 已选方案列表。
  /// 主 App 部署后当前方案就是 rime_ice；旧设备还没重新部署时，
  /// 当前方案若选不上（build 里没有），就落到 rime_ice，不再静默退回 ASCII。
  /// 返回选中的方案 ID 与 selectSchema 是否成功。
  func setupRimeInputSchema() -> (schemaId: String?, ok: Bool) {
    // 3.2.7：九宫格键盘自动用雾凇「中文九键」t9 方案（数字键码 2–9 → 拼音），
    // 不改用户选的当前方案（currentSchema），离开九宫格时切回。
    if wantsT9Schema {
      if Rime.shared.setSchema(Self.t9SchemaId) {
        t9SchemaActive = true
        return (Self.t9SchemaId, true)
      }
      Logger.statistics.error("rime set t9 schema failed (not deployed?)")
    }
    t9SchemaActive = false
    var candidates: [RimeSchema] = []
    if let currentSchema {
      candidates.append(currentSchema)
    }
    let allKnown = schemas + selectSchemas
    if let ice = allKnown.first(where: { $0.schemaId == "rime_ice" }), !candidates.contains(ice) {
      candidates.append(ice)
    }
    candidates.append(contentsOf: selectSchemas.filter { !candidates.contains($0) })
    guard !candidates.isEmpty else {
      Logger.statistics.error("rime select schemas is empty.")
      return (nil, false)
    }
    for schema in candidates {
      let handle = Rime.shared.setSchema(schema.schemaId)
      Logger.statistics.info("self.rimeEngine set schema: \(schema.schemaName), handle = \(handle)")
      if handle {
        if currentSchema?.schemaId != schema.schemaId {
          self.currentSchema = schema
        }
        return (schema.schemaId, true)
      }
    }
    Logger.statistics.error("rime set schema failed, tried: \(candidates.map { $0.schemaId })")
    return (candidates.first?.schemaId, false)
  }

  static let t9SchemaId = "t9"

  /// 九宫格键盘出现/离开时调用：需要时在 t9 与用户方案之间切换（会清掉正在组的拼音）。
  /// 引擎没跑时只记下意向，start() 里 setupRimeInputSchema 会照此选方案。
  @MainActor
  @discardableResult
  func syncT9Schema(nineGrid: Bool) -> Bool {
    wantsT9Schema = nineGrid
    guard isRunning, nineGrid != t9SchemaActive else { return false }
    if !userInputKey.isEmpty { reset() }
    _ = setupRimeInputSchema()
    return true
  }

  /// 切换最近一次输入方案
  @MainActor
  func switchLatestInputSchema() {
    let latestSchema: RimeSchema
    if let schema = self.latestSchema {
      latestSchema = schema
    } else {
      // 过滤掉当前输入方案，取第一个方案为上个方案
      let selectSchemas = selectSchemas.filter { $0.schemaId != self.currentSchema?.schemaId }
      guard selectSchemas.count > 0 else {
        Logger.statistics.error("rime select schemas count less than 1.")
        return
      }
      latestSchema = selectSchemas[0]
    }
    let handle = Rime.shared.setSchema(latestSchema.schemaId)
    Logger.statistics.info("self.rimeEngine set latest schema: \(latestSchema.schemaName), handle = \(handle)")
    if handle {
      self.latestSchema = self.currentSchema
      self.currentSchema = latestSchema
    }
    self.reset()
  }

  /// 触发 RIME 的 switcher
  @MainActor
  func switcher() {
    guard !hotKeys.isEmpty else { return }
    let hotkey = hotKeys[0] // 取第一个
    let hotKeyCode = RimeContext.hotKeyCodeMapping[hotkey, default: XK_F4]
    let hotKeyModifier = RimeContext.hotKeyCodeModifiersMapping[hotkey, default: Int32(0)]
    Logger.statistics.info("rimeSwitcher hotkey = \(hotkey), hotkeyCode = \(hotKeyCode), modifier = \(hotKeyModifier)")
    _ = Rime.shared.inputKeyCode(hotKeyCode, modifier: hotKeyModifier)
    syncContext()
  }

  /// 3.2.55: 按展示位置选候选（空格/首选等）：翻译成候选自带 index 再选，
  /// 前缀学习候选置顶时位置与引擎索引不一致，不能直传位置。
  @MainActor
  func selectCandidateAtPosition(_ position: Int) {
    guard suggestions.indices.contains(position) else {
      selectCandidate(index: position)
      return
    }
    selectCandidate(index: suggestions[position].index)
  }

  /// 根据索引选择候选字
  @MainActor
  func selectCandidate(index: Int) {
    // 3.2.54: 负数索引为九键前缀学习候选
    if index < 0 {
      _ = selectPrefixCandidate(index: index)
      return
    }
    // 3.2.19: 预测展示中先走预测点选（直接上屏，不经 Rime 菜单）
    if selectPrediction(index: index) { return }
    _ = Rime.shared.selectCandidate(index: index)
    syncContext()
  }

  /// 3.2.54: 九键键位前缀学习存储（懒建：App Group 根目录 t9_prefix_learned.json）。
  var t9PrefixLearningStore: T9PrefixLearningStore {
    if let existing = t9PrefixLearningStoreStorage { return existing }
    let url = AppGroupResolver.resolvedGroupURL?
      .appendingPathComponent("t9_prefix_learned.json")
    let created = T9PrefixLearningStore(storeURL: url)
    t9PrefixLearningStoreStorage = created
    return created
  }

  /// 3.2.54: 点选九键前缀学习候选：按完整键位串记录，清组字后直接上屏并链式预测。
  @MainActor
  @discardableResult
  func selectPrefixCandidate(index: Int) -> Bool {
    let candidateIndex = -index - 1
    guard prefixCandidates.indices.contains(candidateIndex) else { return false }
    let word = prefixCandidates[candidateIndex]
    let entries = t9PrefixLearningStore.suggestions(forPrefix: lastT9InputKeys, limit: 3)
    if let entry = entries.first(where: { $0.word == word }) {
      t9PrefixLearningStore.record(keys: entry.keys, word: word)
    }
    Rime.shared.cleanComposition()
    publishPredictionCommit(word)
    suggestions = []
    refreshPredictions(afterCommit: word)
    prefixCandidates = []
    lastT9InputKeys = ""
    return true
  }

  // 同步中文简繁状态
  func syncTraditionalSimplifiedChineseMode(simplifiedModeKey: String) {
    // 获取运行时状态
    let simplifiedModeValue = Rime.shared.simplifiedChineseMode(key: simplifiedModeKey)

    // 获取文件中保存状态
    let value = Rime.shared.API().getCustomize("patch/\(simplifiedModeKey)") ?? ""
    if value.isEmpty {
      // 首次加载保存简繁状态
      let handled = Rime.shared.API().customize(simplifiedModeKey, stringValue: String(simplifiedModeValue))
      Logger.statistics.info("syncTraditionalSimplifiedChineseMode() first save. key: \(simplifiedModeKey), value: \(simplifiedModeValue), handled: \(handled)")
    } else {
//      let handled = Rime.shared.setSimplifiedChineseMode(key: simplifiedModeKey, value: (value as NSString).boolValue)
//      Logger.statistics.info("syncTraditionalSimplifiedChineseMode() set runtime state. key: \(simplifiedModeKey), value: \(value), handled: \(handled)")
    }
  }

  /// rime 中文简繁状态切换
  func switchTraditionalSimplifiedChinese(_ simplifiedModeKey: String) {
    let simplifiedModeValue = Rime.shared.simplifiedChineseMode(key: simplifiedModeKey)

    // 设置运行时状态
    Rime.shared.setSimplifiedChineseMode(key: simplifiedModeKey, value: !simplifiedModeValue)
    Logger.statistics.info("switchTraditionalSimplifiedChinese key: \(simplifiedModeKey), value: \(!simplifiedModeValue)")

    // 保存运行时状态
    let handled = Rime.shared.API().customize(simplifiedModeKey, stringValue: String(!simplifiedModeValue))
    Logger.statistics.info("switchTraditionalSimplifiedChinese save file state. key: \(simplifiedModeKey), value: \(!simplifiedModeValue), handled: \(handled)")
  }

  /// 中英切换
  @MainActor
  func switchEnglishChinese() {
    self.reset()
    self.asciiMode.toggle()
    Rime.shared.asciiMode(asciiMode)
  }
}

// MARK: implementation IRimeNotificationDelegate

extension RimeContext: IRimeNotificationDelegate {
  public func onDeployStart() {
    Logger.statistics.info("HamsterRimeNotification: onDeployStart")
  }

  public func onDeploySuccess() {
    Logger.statistics.info("HamsterRimeNotification: onDeploySuccess")
  }

  public func onDeployFailure() {
    Logger.statistics.info("HamsterRimeNotification: onDeployFailure")
  }

  @MainActor
  public func onChangeMode(_ option: String) {
    Logger.statistics.info("HamsterRimeNotification: onChangeMode, mode: \(option)")

    let optionState = !option.hasPrefix("!")
    let optionName = optionState ? option : String(option.dropFirst())

    if optionValueCache[optionName] == nil {
      optionValueCache[optionName] = [
        true: Rime.shared.getStateLabel(option: optionName, state: true, abbreviated: true),
        false: Rime.shared.getStateLabel(option: optionName, state: false, abbreviated: true),
      ]
    }

    // 中英模式
    if option.hasSuffix("ascii_mode") {
      self.setAsciiMode(optionState)
    }

    // 设置 rime option 对应的值
    self.optionState = optionValueCache[optionName]?[optionState]
  }

  @MainActor
  public func onLoadingSchema(_ loadSchema: String) {
    Logger.statistics.info("HamsterRimeNotification: onLoadingSchema, schema: \(loadSchema)")
    Task {
      let currentSchema = self.currentSchema
      let schemaID = loadSchema.split(separator: "/").map { String($0) }[0]
      guard !schemaID.isEmpty, currentSchema?.schemaId != schemaID else { return }
      // 从当前全部方案列表中获取
      guard let changeSchema = self.schemas.first(where: { $0.schemaId == schemaID }) else { return }
      self.setCurrentSchema(changeSchema)
      self.optionState = changeSchema.schemaName
      Logger.statistics.info("loading schema callback: currentSchema = \(changeSchema.schemaName), latestSchema = \(currentSchema?.schemaName)")
    }
  }
}

// MARK: - 文字输入处理

public extension RimeContext {
  /**
   RIME引擎尝试处理输入文字
   */
  @MainActor
  func tryHandleInputText(_ text: String) -> Bool {
    // 3.2.19: 新输入开始，预测让位
    clearPredictions()
    // 由rime处理全部符号
    let handled = Rime.shared.inputKey(text)

    // 处理失败则返回 inputText
    guard handled else { return false }

    self.syncContext()

    return true
  }

  @MainActor
  func tryHandleReplaceInputTexts(_ text: String, startPos: Int, count: Int) -> Bool {
    guard Rime.shared.replaceInputKeys(text, startPos: startPos, count: count) else { return false }
    self.selectCandidatePinyin = (text, startPos, count)
    self.syncContext()
    return true
  }

  func getInputKeys() -> String {
    Rime.shared.getInputKeys()
  }

  /**
   RIME引擎尝试处理输入编码
   */
  @MainActor
  func tryHandleInputCode(_ code: Int32, modifier: Int32 = 0) -> Bool {
    // 3.2.19: 新输入开始，预测让位
    clearPredictions()
    // 由rime处理全部符号
    let handled = Rime.shared.inputKeyCode(code, modifier: modifier)
    // 处理失败则返回 inputText
    guard handled else { return false }

    self.syncContext()

    return true
  }

  /// 同步context: 主要是获取当前引擎提供的候选文字, 同时更新rime published属性 userInputKey
  @MainActor
  func syncContext() {
    self.pageIndex = 0
    self.rimeContext = Rime.shared.context()
    let userInputText = rimeContext?.composition?.preedit ?? ""
    let commitText = Rime.shared.getCommitText()
    var candidates = [CandidateSuggestion]()
    if !useContextPaging {
      var highlightIndex = 0
      if let menu = rimeContext?.menu {
        highlightIndex = Int(menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
      }
      candidates = self.candidateListLimit(index: candidateIndex, highlightIndex: highlightIndex, count: maximumNumberOfCandidateWords)
    }

    // Logger.statistics.debug("syncContext: userInputText = \(userInputText), commitText = \(commitText)")

    // 查看输入法状态
    let status = Rime.shared.status()

    // 注意：commitText 值的修改需要在修改 userInputKey 之前，
    // 因为 userInputKey 是 @Published，观测其值时会用到 commitText，所以如果 commitText 值修改滞后，会造成读取 commitText 不正确

    // 如果输入状态不是待组字阶段, 则重置输入法
    if !status.isComposing {
      // 3.2.54: 九键一次上屏结束，用组字期间捕获的键位串记录完整键位 → 词。
      if t9SchemaActive, !commitText.isEmpty, !lastT9InputKeys.isEmpty {
        t9PrefixLearningStore.record(keys: lastT9InputKeys, word: commitText)
      }
      self.commitText = commitText
      self.reset()
      // 3.2.19: 一次上屏结束——九键下刷新下文预测（reset 已清候选，
      // 有预测时由 refresh 填回 suggestions）。
      refreshPredictions(afterCommit: commitText)
      return
    }

    // 3.2.54: 捕获当前九键键位串（只保留数字），供前缀查询与上屏记录。
    let currentT9Keys = getInputKeys().filter { $0.isNumber }
    self.lastT9InputKeys = currentT9Keys

    // 注意赋值顺序
    self.userInputKey = userInputText
    self.commitText = commitText
    self.suggestions = applyPrefixCandidates(to: candidates, currentKeys: currentT9Keys)
  }

  /// 3.2.54: 九键键位前缀候选与 Rime 候选按 text 去重。
  /// 3.2.65: Rime 选中的候选（isAutocomplete，空格上屏的那个）排第一，
  /// 前缀预测词紧随其后，其余 Rime 候选照原序跟在后面。
  @MainActor
  func applyPrefixCandidates(to candidates: [CandidateSuggestion], currentKeys: String) -> [CandidateSuggestion] {
    guard t9SchemaActive, currentKeys.count >= 4 else {
      prefixCandidates = []
      return candidates
    }
    let entries = t9PrefixLearningStore.suggestions(forPrefix: currentKeys, limit: 3)
    prefixCandidates = entries.map { $0.word }
    guard !entries.isEmpty else { return candidates }
    let highlightedText = candidates.first(where: { $0.isAutocomplete })?.text
    let prefixTexts = Set(entries.map { $0.word })
    var filtered = candidates.filter { !prefixTexts.contains($0.text) }
    var prefixSuggestions = entries.enumerated().map { index, entry in
      CandidateSuggestion(
        index: -(index + 1),
        label: "",
        text: entry.word,
        isAutocomplete: entry.word == highlightedText
      )
    }
    if let highlightPosition = filtered.firstIndex(where: { $0.isAutocomplete }) {
      let highlighted = filtered.remove(at: highlightPosition)
      return [highlighted] + prefixSuggestions + filtered
    }
    if let prefixPosition = prefixSuggestions.firstIndex(where: { $0.isAutocomplete }) {
      let highlighted = prefixSuggestions.remove(at: prefixPosition)
      return [highlighted] + prefixSuggestions + filtered
    }
    return prefixSuggestions + filtered
  }

  /// 分页：下一页
  @MainActor
  func nextPage() {
    self.pageIndex += 1
    var highlightIndex = 0
    if let menu = rimeContext?.menu {
      highlightIndex = Int(menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
    }
    let candidates = self.candidateListLimit(index: candidateIndex, highlightIndex: highlightIndex, count: maximumNumberOfCandidateWords)
    if !candidates.isEmpty {
      self.suggestions.append(contentsOf: candidates)
    } else {
      self.pageIndex -= 1
    }
  }

  /// 获取候选列表
  func candidateListLimit(index: Int, highlightIndex: Int, count: Int) -> [CandidateSuggestion] {
    // TODO: 最大候选文字数量
    let candidates = Rime.shared.candidateListWithIndex(index: index, andCount: count)
    var result: [CandidateSuggestion] = []
    // 候选文字首个索引
    let candidateIndex = self.candidateIndex
    for (index, candidate) in candidates.enumerated() {
      let index = candidateIndex + index
      let suggestion = CandidateSuggestion(
        index: index,
        label: "\(index + 1)",
        text: candidate.text,
        title: candidate.text,
        isAutocomplete: index == highlightIndex,
        subtitle: candidate.comment
      )
      result.append(suggestion)
    }
    return result
  }

  @MainActor
  func deleteBackward() {
    _ = Rime.shared.inputKeyCode(XK_BackSpace)
    self.syncContext()
  }

  /// 删除用户输入，且不需要同步 RIME 上下文
  /// 注意：此方法是 T9 拼音用来做删除操作的
  @MainActor
  func deleteBackwardNotSync() {
    _ = Rime.shared.inputKeyCode(XK_BackSpace)
  }

  @MainActor
  func inputKeyNotSync(_ text: String) -> Bool {
    Rime.shared.inputKey(text)
  }

  @MainActor
  func getCaretPosition() -> Int {
    Rime.shared.getCaretPosition()
  }

  @MainActor
  func setCaretPosition(_ position: Int) {
    Rime.shared.setCaretPosition(position)
  }

  @MainActor
  func getContext() -> IRimeContext {
    Rime.shared.context()
  }
}

// MARK: - static properties

public extension RimeContext {
  /// switcher hotkeys 键值映射
  static let hotKeyCodeMapping = [
    "f4": XK_F4,
    "control+grave": Int32("`".utf8.first!),
    "control+shift+grave": Int32("`".utf8.first!),
  ]

  static let hotKeyCodeModifiersMapping = [
    "f4": Int32(0),
    "control+grave": RimeModifier.kControlMask,
    "control+shift+grave": RimeModifier.kControlMask | RimeModifier.kShiftMask,
  ]

  static let keyCodeMapping: [String: Int32] = [
    "0": XK_0,
    "1": XK_1,
    "2": XK_2,
    "3": XK_3,
    "4": XK_4,
    "5": XK_5,
    "6": XK_6,
    "7": XK_7,
    "8": XK_8,
    "9": XK_9,

    "A": XK_A,
    "B": XK_B,
    "C": XK_C,
    "D": XK_D,
    "E": XK_E,
    "F": XK_F,
    "J": XK_J,
    "H": XK_H,
    "I": XK_I,
    "G": XK_G,
    "K": XK_K,
    "L": XK_L,
    "M": XK_M,
    "N": XK_N,
    "O": XK_O,
    "P": XK_P,
    "Q": XK_Q,
    "R": XK_R,
    "S": XK_S,
    "T": XK_T,
    "U": XK_U,
    "V": XK_V,
    "W": XK_W,
    "X": XK_X,
    "Y": XK_Y,
    "Z": XK_Z,

    "a": XK_a,
    "b": XK_b,
    "c": XK_c,
    "d": XK_d,
    "e": XK_e,
    "f": XK_f,
    "j": XK_j,
    "h": XK_h,
    "i": XK_i,
    "g": XK_g,
    "k": XK_k,
    "l": XK_l,
    "m": XK_m,
    "n": XK_n,
    "o": XK_o,
    "p": XK_p,
    "q": XK_q,
    "r": XK_r,
    "s": XK_s,
    "t": XK_t,
    "u": XK_u,
    "v": XK_v,
    "w": XK_w,
    "x": XK_x,
    "y": XK_y,
    "z": XK_z,

    "f1": XK_F1,
    "F1": XK_F1,
    "f2": XK_F2,
    "F2": XK_F2,
    "f3": XK_F3,
    "F3": XK_F3,
    "f4": XK_F4,
    "F4": XK_F4,
    "f5": XK_F5,
    "F5": XK_F5,
    "f6": XK_F6,
    "F6": XK_F6,
    "f7": XK_F7,
    "F7": XK_F7,
    "f8": XK_F8,
    "F8": XK_F8,
    "f9": XK_F9,
    "F9": XK_F9,
    "f10": XK_F10,
    "F10": XK_F10,
    "f11": XK_F11,
    "F11": XK_F11,
    "f12": XK_F12,
    "F12": XK_F12,
    "f13": XK_F13,
    "F13": XK_F13,
    "f14": XK_F14,
    "F14": XK_F14,

    "home": XK_Home,
    "Home": XK_Home,
    "pageup": XK_Page_Up,
    "page_up": XK_Page_Up,
    "pagedown": XK_Page_Down,
    "page_down": XK_Page_Down,
    "begin": XK_Begin,
    "Begin": XK_Begin,
    "end": XK_End,
    "End": XK_End,
    "left": XK_Left,
    "Left": XK_Left,
    "right": XK_Right,
    "Right": XK_Right,
    "Prior": XK_Prior,
    "prior": XK_Prior,
    "Next": XK_Next,
    "next": XK_Next,
    "up": XK_Up,
    "Up": XK_Up,
    "down": XK_Down,
    "Down": XK_Down,
    "tab": XK_Tab,
    "Tab": XK_Tab,
    "space": XK_space,
    "Space": XK_space,
    "return": XK_Return,
    "Return": XK_Return,
    "delete": XK_Delete,
    "Delete": XK_Delete,
    "backspace": XK_BackSpace,
    "Backspace": XK_BackSpace,
    "esc": XK_Escape,
    "Esc": XK_Escape,
    "ESC": XK_Escape,
    "shift_l": XK_Shift_L,
    "shift_r": XK_Shift_R,
    // "enter": XK_KP_Enter, // 小键盘的 enter 键
    "minus": XK_minus, // 减号 -
    "-": XK_minus, // 减号 -
    "equal": XK_equal, // 等号 =
    "=": XK_equal, // 等号 =
    "comma": XK_comma, // 逗号 ,
    ",": XK_comma, // 逗号 ,
    "period": XK_period, // 句号 .
    ".": XK_period, // 句号 .
    "semicolon": XK_semicolon, // 分号 ;
    ";": XK_semicolon,

    "grave": XK_grave, // 反引号 backtick quotes
    "`": XK_grave,

    "backslash": XK_backslash, // \
    "\\": XK_backslash,

    "bracketleft": XK_bracketleft, // [
    "[": XK_bracketleft,

    "bracketright": XK_bracketright, // ]
    "]": XK_bracketright,

    "apostrophe": XK_apostrophe, // ' 所有格符号, 单词内部的省略
    "'": XK_apostrophe,
  ]

  static let modifierMapping: [String: Int32] = [
    "shift": RimeModifier.kShiftMask,
    "Shift": RimeModifier.kShiftMask,
    "Control": RimeModifier.kControlMask,
    "control": RimeModifier.kControlMask,
    "ctrl": RimeModifier.kControlMask,
    "alt": RimeModifier.kAltMask,
    "Alt": RimeModifier.kAltMask,
    "command": RimeModifier.kSuperMask,
    "cmd": RimeModifier.kSuperMask,
    "capslock": RimeModifier.kLockMask,
    "cap": RimeModifier.kLockMask,
  ]
}

// MARK: - T9 拼音处理

public extension RimeContext {
  /// 获取拼音候选列表
  @MainActor
  func getPinyinCandidates() -> [String] {
    var pinyinList = [String]()
    guard let preedit = rimeContext?.composition.preedit, !preedit.isEmpty else { return pinyinList }

    // 删除音节
    var prePinypin = preedit.replacingOccurrences(of: " ", with: "")
    guard !prePinypin.isEmpty else { return pinyinList }

    // 删除开头非数字字符
    while !prePinypin.isEmpty {
      if let firstCharacter = prePinypin.first, firstCharacter.isNumber {
        break
      }
      prePinypin.removeFirst()
    }

    // 拼写区非数字情况，取最后一个音节的拼音列表
    if prePinypin.isEmpty {
      // 如果不包含 t9 拼音，则使用最后一个拼音音节
      if var lastPinyin = preedit.split(separator: " ").last {
        // 音节可能会丢失，这里需要删除非字母的字符
        // 注意: 小心死循环
        while !lastPinyin.isEmpty {
          if let first = lastPinyin.first, first.isLowercase {
            break
          }
          _ = lastPinyin.removeFirst()
        }

        if var firstT9Pinyin = pinyinToT9Mapping[String(lastPinyin)] {
          /// 遍历包含的全部拼音子串
          while !firstT9Pinyin.isEmpty {
            if let list = t9ToPinyinMapping[firstT9Pinyin] {
              pinyinList.append(contentsOf: list)
            }
            _ = firstT9Pinyin.popLast()
          }
        }
      }
    } else {
      // 使用 trie 结构判断 pre 的字符
      for count in 1 ... prePinypin.count {
        let sub = String(prePinypin.prefix(count))
        if !t9PinyinTrie.contains(sub) {
          break
        }
        if let subList = t9ToPinyinMapping[sub] {
          pinyinList.append(contentsOf: subList)
        }
      }
    }

    return pinyinList.sorted(by: {
      if $0.count > $1.count {
        return true
      }

      if $0.count == $1.count {
        if let _ = Int($0) {
          return false
        }

        if let _ = Int($1) {
          return false
        }

        return $0 < $1
      }

      return false
    })
  }
}
