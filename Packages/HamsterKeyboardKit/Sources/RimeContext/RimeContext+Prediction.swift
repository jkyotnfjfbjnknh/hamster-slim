//
//  RimeContext+Prediction.swift
//  九键下文预测（3.2.19，皇上令：只做九键，26 键中文布局不动）：
//
//  - 触发：t9 方案下，一次上屏结束（syncContext 走非组字分支）后，
//    若上屏词有搭配，就把预测词放进 suggestions 顶替空候选栏展示。
//  - 点选：selectCandidate 先过 selectPrediction——预测激活时按预测词
//    直接上屏（不经 Rime 菜单），并链式给出下一轮预测。
//  - 退出：任何新的编码输入（tryHandleInputText/Code）先清预测，
//    候选栏随即回到 Rime 候选；reset() 也清。
//  - 学习：真实发生的相邻上屏词对记进 NextWordPredictor 的本地
//    学习表（App Group 内 JSON），下次同词头时学到的搭配排前面。
//  - 数据与引擎完全分离：预测不读写 Rime 会话，引擎零感知。
//

import Foundation
import HamsterKit

public extension RimeContext {
  /// 预测器实例（懒建：学习表文件在 App Group 容器根目录）。
  var nextWordPredictor: NextWordPredictor {
    if let existing = predictionPredictorStorage { return existing }
    let url = AppGroupResolver.resolvedGroupURL?
      .appendingPathComponent("next_word_learned.json")
    let created = NextWordPredictor(storeURL: url)
    // 3.2.21: 语料统计表随词库包落在 Rime build 目录（组 Rime/build 优先，
    // SharedSupport/build 次之，沙盒 SharedSupport 兜底）；无表时预测器
    // 自动只用学习 + 种子表。
    let buildDirs: [URL] = [
      FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("build", isDirectory: true),
      FileManager.appGroupSharedSupportDirectoryURL.appendingPathComponent("build", isDirectory: true),
      FileManager.sandboxSharedSupportDirectory.appendingPathComponent("build", isDirectory: true),
    ]
    created.fileTable = NextWordFileTable(
      candidateURLs: buildDirs.map { $0.appendingPathComponent("nextword.tsv") })
    predictionPredictorStorage = created
    return created
  }

  /// 一次上屏结束后刷新预测（由 syncContext 非组字分支调用）。
  /// commitText 为空/非中文时只清状态、不触发。
  @MainActor
  func refreshPredictions(afterCommit text: String) {
    // 3.2.24: 空上屏（引擎启动完成等无上屏的 sync）不许清预测——
    // 3.2.22 真机实测：弹出时播好的种被随后到达的启动 sync 抹掉，
    // 表现为「刚弹出来没有、移动光标才有」。预测的清除另有专路
    // （新输入 clearPredictions、切字段 reset、退格分支）。
    if text.isEmpty { return }
    if let previous = lastCommittedForPrediction,
       NextWordPredictor.isPredictable(previous),
       NextWordPredictor.isPredictable(text)
    {
      nextWordPredictor.record(previous: previous, next: text)
    }
    if !text.isEmpty {
      lastCommittedForPrediction = text
    }
    guard t9SchemaActive, NextWordPredictor.isPredictable(text) else {
      predictionCandidates = []
      return
    }
    applyPredictions(after: text)
  }

  /// 按词计算预测并写入 suggestions（候选栏即时展示）。
  @MainActor
  func applyPredictions(after word: String) {
    let words = nextWordPredictor.predictions(after: word, limit: 9)
    predictionCandidates = words
    if !words.isEmpty {
      suggestions = words.enumerated().map { index, word in
        CandidateSuggestion(index: index, label: "", text: word)
      }
    }
  }

  /// 预测点选：激活且索引合法时消费这次点选（直接上屏 + 链式预测），返回 true。
  @MainActor
  func selectPrediction(index: Int) -> Bool {
    guard predictionCandidates.indices.contains(index) else { return false }
    let word = predictionCandidates[index]
    if let previous = lastCommittedForPrediction {
      nextWordPredictor.record(previous: previous, next: word)
    }
    lastCommittedForPrediction = word
    predictionCandidates = []
    // 与 Rime 上屏同一条路：置 commitText + 发 userInputKey 事件，
    // 控制器观测端会把 commitText 写进 documentProxy。
    publishPredictionCommit(word)
    // 链式：为刚上屏的预测词再算一轮
    if t9SchemaActive {
      applyPredictions(after: word)
    }
    return true
  }

  /// 清除当前预测展示（新输入开始时调用；不动 lastCommittedForPrediction）。
  @MainActor
  func clearPredictions() {
    predictionCandidates = []
  }

  /// 键盘弹出/光标落位时按光标前文播种预测（3.2.22）：此前预测只在
  /// 本次会话内上屏后才触发，键盘一弹出是空白。播种只算预测、不记
  /// 学习（不是真实发生的上屏词对）；组字中不播种。
  @MainActor
  func seedPredictionsFromDocumentContext(_ context: String?) {
    guard t9SchemaActive, userInputKey.isEmpty else { return }
    guard let tail = NextWordPredictor.documentTailForPrediction(context) else { return }
    lastCommittedForPrediction = tail
    applyPredictions(after: tail)
  }
}
