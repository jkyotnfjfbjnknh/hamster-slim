//
//  EnglishCandidateBarLayoutTest.swift
//
//  3.2.32 真机两处回归的复现测试（液态玻璃 + 英文 26 键）：
//  1. 候选栏先按中文九宫格创建、再切英文时，约束没有重算，英文候选
//     被顶到栏底压到第一排字母键。
//  2. 展开候选区后点选英文候选（候选清空），状态卡在 expand，键盘
//     视图被移除、只剩收起键盘按钮停在空白区中间。
//

import Combine
import Foundation
import HamsterKit
import UIKit
import XCTest

@testable import HamsterKeyboardKit

final class EnglishCandidateBarLayoutTest: XCTestCase {
  private func makeContext() -> KeyboardContext {
    let toolbar = KeyboardToolbarConfiguration(
      enableToolbar: true,
      heightOfToolbar: 40,
      heightOfCodingArea: 15,
      swipePaging: true)
    let keyboard = KeyboardConfiguration(
      useKeyboardType: "chineseNineGrid",
      liquidGlassStyle: true,
      doubaoStyle: false)
    let context = KeyboardContext()
    context.hamsterConfiguration = HamsterConfiguration(toolbar: toolbar, keyboard: keyboard)
    context.deviceType = .phone
    context.interfaceOrientation = .portrait
    context.screenSize = CGSize(width: 440, height: 956)
    context.setKeyboardType(.chineseNineGrid)
    return context
  }

  private func makeStyle(_ context: KeyboardContext) -> CandidateBarStyle {
    StandardKeyboardAppearance(keyboardContext: context).candidateBarStyle
  }

  /// 3.2.32 问题1：中文九宫格下创建的候选栏切到英文后，约束必须按字母
  /// 布局重算（无拼音行、候选区从栏顶开始、满高），不能沿用九宫格的
  /// 15pt 拼音行 + 10pt 留空。
  func testEnglishCandidateBarReloadsConstraintsAfterSwitchingFromNineGrid() {
    let context = makeContext()
    XCTAssertTrue(context.isLiquidGlassEnabled)
    let rimeContext = RimeContext()
    let bar = CandidateBarView(
      style: makeStyle(context),
      actionHandler: StubKeyboardActionHandler(),
      keyboardContext: context,
      rimeContext: rimeContext)
    bar.frame = CGRect(x: 0, y: 0, width: 440, height: context.heightOfToolbar)
    bar.layoutIfNeeded()

    // 修前对照：中文九宫格几何（拼音行 15 + 留空 10 = 候选区顶 25）。
    XCTAssertEqual(bar.phoneticLabel.frame.height, context.heightOfCodingArea, accuracy: 0.5)
    XCTAssertEqual(bar.candidatesArea.frame.minY, context.heightOfCodingArea + CandidateBarView.liquidGlassDividerGap, accuracy: 0.5)

    let switched = expectation(description: "bar relayouts after keyboard type switch")
    let token = context.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { _ in switched.fulfill() }
    context.setKeyboardType(.alphabetic(.lowercased))
    wait(for: [switched], timeout: 1)
    token.cancel()
    bar.setNeedsLayout()
    bar.layoutIfNeeded()

    XCTAssertEqual(bar.phoneticLabel.frame.height, 0, accuracy: 0.5)
    XCTAssertEqual(bar.candidatesArea.frame.minY, 0, accuracy: 0.5)
    XCTAssertEqual(bar.candidatesArea.frame.height, context.heightOfToolbar, accuracy: 0.5)
    XCTAssertEqual(bar.controlStateView.frame.height, context.heightOfToolbar, accuracy: 0.5)
  }

  /// 3.2.32 问题2：展开候选区后英文候选被清空（点选候选即走这条），
  /// 候选区必须收回收起态，键盘才能恢复显示。
  func testExpandedEnglishCandidatesCollapseWhenCandidatesEmptied() throws {
    let staged = stageTestWordlist()
    addTeardownBlock {
      for url in staged { try? FileManager.default.removeItem(at: url) }
    }

    let context = makeContext()
    context.setKeyboardType(.alphabetic(.lowercased))
    context.englishSuggestionStore.update(contextBeforeInput: "hel", contextAfterInput: nil)
    XCTAssertFalse(
      context.englishSuggestionStore.candidates.isEmpty,
      "test wordlist (help/hello) must produce candidates for 'hel'")

    let view = CandidateWordsCollectionView(
      style: makeStyle(context),
      keyboardContext: context,
      actionHandler: StubKeyboardActionHandler(),
      rimeContext: RimeContext())
    view.frame = CGRect(x: 0, y: 0, width: 440, height: context.heightOfToolbar)
    view.layoutIfNeeded()

    let expanded = expectation(description: "candidates view state is expanded")
    let expandToken = context.$candidatesViewState
      .receive(on: DispatchQueue.main)
      .filter { $0 == .expand }
      .first()
      .sink { _ in expanded.fulfill() }
    context.candidatesViewState = .expand
    wait(for: [expanded], timeout: 1)
    expandToken.cancel()
    XCTAssertEqual(context.candidatesViewState, .expand)

    var sawExpand = false
    let collapsed = expectation(description: "expanded candidates collapse when english candidates empty")
    let collapseToken = context.$candidatesViewState
      .receive(on: DispatchQueue.main)
      .sink { state in
        if state == .expand {
          sawExpand = true
        } else if sawExpand, state == .collapse {
          collapsed.fulfill()
        }
      }

    let proxy = FakeTextDocumentProxy()
    proxy.text = "hel"
    let candidate = try XCTUnwrap(context.englishSuggestionStore.candidates.first)
    context.englishSuggestionStore.apply(candidate, to: proxy)
    wait(for: [collapsed], timeout: 1)
    collapseToken.cancel()

    XCTAssertEqual(context.candidatesViewState, .collapse)
    XCTAssertEqual(view.candidatesViewState, .collapse)
  }

  /// 在默认词表候选路径里临时放一份小词表；已有词表时不动它。
  private func stageTestWordlist() -> [URL] {
    var staged: [URL] = []
    let content = "hello\nhelp\n"
    for base in [FileManager.appGroupUserDataDirectoryURL, FileManager.sandboxUserDataDirectory] {
      let dir = base.appendingPathComponent("build", isDirectory: true)
      let url = dir.appendingPathComponent("english_words.txt")
      if FileManager.default.fileExists(atPath: url.path) { continue }
      do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
        staged.append(url)
      } catch {
        // 该路径不可写就试下一个候选路径
      }
    }
    return staged
  }
}

private final class StubKeyboardActionHandler: KeyboardActionHandler {
  func canHandle(_ gesture: KeyboardGesture, on action: KeyboardAction) -> Bool { false }
  func handle(_ action: KeyboardAction) {}
  func handle(_ gesture: KeyboardGesture, on action: KeyboardAction) {}
  func handle(_ gesture: KeyboardGesture, on key: Key) {}
  func handleDrag(on action: KeyboardAction, from startLocation: CGPoint, to currentLocation: CGPoint) {}
}
