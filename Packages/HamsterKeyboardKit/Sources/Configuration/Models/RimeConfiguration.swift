//
//  RimeConfiguration.swift
//
//
//  Created by morse on 2023/6/30.
//

import Foundation

/// RIME 偏好设置
public struct RimeConfiguration: Codable, Hashable {
  /// 最大候选字数量
  public var maximumNumberOfCandidateWords: Int?

  /// 简繁切换对应的键
  public var keyValueOfSwitchSimplifiedAndTraditional: String?

  /// RIME 重新部署时，是否覆盖词库文件
  /// 如果使用自造词，需要改为 false, 否则部署时会覆盖键盘自造词文件
  public var overrideDictFiles: Bool?

  /// 覆盖词库文件的正则表达式
  /// 使用场景：
  /// 在开启 overrideDictFiles 后，每次重新部署会按照正则表达式符合的条件翻盖文件
  public var regexOnOverrideDictFiles: [String]?

  /// 拷贝键盘文件至应用沙盒目录的正则表达式，只会拷贝并覆盖符合表达式的文件。
  /// 正则表达式为空时，则使用默认值 ["^.*[.]userdb.*$", "^.*[.]txt$"]
  /// 使用场景：在文件管理功能中，拷贝键盘词库文件至应用
  public var regexOnCopyAppGroupDictFile: [String]?

  /// 中文标点用全角（中文数字/符号层）。默认 true（现行行为）；
  /// 关=始终半角。英文模式下本来就是半角，不受此项影响。
  public var fullShapePunctuation: Bool?

  /// Emoji 候选开关。默认 true（与 rime_ice 方案 switches 里 emoji 的 reset: 1 一致，即默认开）。
  public var emojiCandidateEnabled: Bool?

  /// 整句语言模型（万象 LTS 简体语法模型）开关。nil 视为开。改动后需重新部署。
  public var enableGrammarModel: Bool?

  /// 模糊拼音（3.2.5）：选中的模糊音对 id（如 "z-zh"、"n-l"、"in-ing"）。nil/空=不开。改动后需重新部署。
  public var fuzzyPinyin: [String]?

  /// 清空个人词库令牌（3.2.5）：主 App 每次「清空」生成新 UUID；键盘发现与本地记录不同就删掉自己沙盒里的用户词库。
  public var userDictionaryResetToken: String?

  public init(maximumNumberOfCandidateWords: Int? = nil, keyValueOfSwitchSimplifiedAndTraditional: String? = nil, overrideDictFiles: Bool? = nil, regexOnOverrideDictFiles: [String]? = nil, regexOnCopyAppGroupDictFile: [String]? = nil, fullShapePunctuation: Bool? = nil, emojiCandidateEnabled: Bool? = nil, enableGrammarModel: Bool? = nil, fuzzyPinyin: [String]? = nil, userDictionaryResetToken: String? = nil) {
    self.maximumNumberOfCandidateWords = maximumNumberOfCandidateWords
    self.keyValueOfSwitchSimplifiedAndTraditional = keyValueOfSwitchSimplifiedAndTraditional
    self.overrideDictFiles = overrideDictFiles
    self.regexOnOverrideDictFiles = regexOnOverrideDictFiles
    self.regexOnCopyAppGroupDictFile = regexOnCopyAppGroupDictFile
    self.fullShapePunctuation = fullShapePunctuation
    self.emojiCandidateEnabled = emojiCandidateEnabled
    self.enableGrammarModel = enableGrammarModel
    self.fuzzyPinyin = fuzzyPinyin
    self.userDictionaryResetToken = userDictionaryResetToken
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.maximumNumberOfCandidateWords = try container.decodeIfPresent(Int.self, forKey: .maximumNumberOfCandidateWords)
    self.keyValueOfSwitchSimplifiedAndTraditional = try container.decodeIfPresent(String.self, forKey: .keyValueOfSwitchSimplifiedAndTraditional)
    self.overrideDictFiles = try container.decodeIfPresent(Bool.self, forKey: .overrideDictFiles)
    self.regexOnOverrideDictFiles = try container.decodeIfPresent([String].self, forKey: .regexOnOverrideDictFiles)
    self.regexOnCopyAppGroupDictFile = try container.decodeIfPresent([String].self, forKey: .regexOnCopyAppGroupDictFile)
    self.fullShapePunctuation = try container.decodeIfPresent(Bool.self, forKey: .fullShapePunctuation)
    self.emojiCandidateEnabled = try container.decodeIfPresent(Bool.self, forKey: .emojiCandidateEnabled)
    self.enableGrammarModel = try container.decodeIfPresent(Bool.self, forKey: .enableGrammarModel)
    self.fuzzyPinyin = try container.decodeIfPresent([String].self, forKey: .fuzzyPinyin)
    self.userDictionaryResetToken = try container.decodeIfPresent(String.self, forKey: .userDictionaryResetToken)
  }

  enum CodingKeys: CodingKey {
    case maximumNumberOfCandidateWords
    case keyValueOfSwitchSimplifiedAndTraditional
    case overrideDictFiles
    case regexOnOverrideDictFiles
    case regexOnCopyAppGroupDictFile
    case fullShapePunctuation
    case emojiCandidateEnabled
    case enableGrammarModel
    case fuzzyPinyin
    case userDictionaryResetToken
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(self.maximumNumberOfCandidateWords, forKey: .maximumNumberOfCandidateWords)
    try container.encodeIfPresent(self.keyValueOfSwitchSimplifiedAndTraditional, forKey: .keyValueOfSwitchSimplifiedAndTraditional)
    try container.encodeIfPresent(self.overrideDictFiles, forKey: .overrideDictFiles)
    try container.encodeIfPresent(self.regexOnOverrideDictFiles, forKey: .regexOnOverrideDictFiles)
    try container.encodeIfPresent(self.regexOnCopyAppGroupDictFile, forKey: .regexOnCopyAppGroupDictFile)
    try container.encodeIfPresent(self.fullShapePunctuation, forKey: .fullShapePunctuation)
    try container.encodeIfPresent(self.emojiCandidateEnabled, forKey: .emojiCandidateEnabled)
    try container.encodeIfPresent(self.enableGrammarModel, forKey: .enableGrammarModel)
    try container.encodeIfPresent(self.fuzzyPinyin, forKey: .fuzzyPinyin)
    try container.encodeIfPresent(self.userDictionaryResetToken, forKey: .userDictionaryResetToken)
  }
}
