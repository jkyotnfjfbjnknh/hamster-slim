//
//  KeyboardButton+Touch.swift
//
//
//  Created by morse on 2023/10/10.
//

import HamsterKit
import OSLog
import UIKit

public extension KeyboardButton {
  // 系统地球图标添加选择系统输入方案
  @objc func handleInputModeListFromView(from: UIView, with: UIEvent) {
    keyboardContext.handleInputModeListFromView(from: from, with: with)
  }

  func tryHandlePress(_ touch: UITouch, event: UIEvent?) {
    guard !isPressed else { return }
    isPressed = true
    updateButtonStyle(isPressed: true)
    pressAction()
    if touch.tapCount > 1 {
      doubleTapAction()
    }
    touchBeginTimestamp = touch.timestamp
    dragStartLocation = touch.location(in: self)
    tryTriggerLongPressAfterDelay()
    tryTriggerRepeatAfterDelay()
  }

  func tryHandleRelease(_ touch: UITouch, event: UIEvent?) {
    guard isPressed else { return }
    if doubaoLongPressCallout != nil {
      commitDoubaoLongPress(cancelled: touch.phase == .cancelled)
      isPressed = false
      updateButtonStyle(isPressed: false)
      touchBeginTimestamp = nil
      dragStartLocation = nil
      longPressDate = nil
      repeatDate = nil
      repeatTimer.stop()
      swipeGestureHandle = nil
      endAction()
      return
    }
    isPressed = false
    updateButtonStyle(isPressed: false)
    touchBeginTimestamp = nil
    dragStartLocation = nil
    longPressDate = nil
    repeatDate = nil
    repeatTimer.stop()

    defer {
      endAction()

      // action 手势结束后重置空格划动激活状态
      if item.action == .space, let actionHandler = actionHandler as? StandardKeyboardActionHandler, actionHandler.isSpaceDragGestureActive {
        actionHandler.isSpaceDragGestureActive = false
      }
    }

    // 取消状态不触发 .release
    if touch.phase != .cancelled {
      // 轻扫手势不触发 release
      if let swipeGestureHandle = swipeGestureHandle {
        swipeGestureHandle()
        self.swipeGestureHandle = nil
      } else {
        // 判断手势区域是否超出当前 bounds
        let currentPoint = touch.location(in: self)
        if bounds.contains(currentPoint) {
          handleReleaseInside()
        } else {
          handleReleaseOutside(currentPoint)
        }
      }
    }
  }

  func tryHandleCancel() {
    removeDoubaoLongPress()
    isPressed = false
    updateButtonStyle(isPressed: false)
    touchBeginTimestamp = nil
    dragStartLocation = nil
    longPressDate = nil
    repeatDate = nil
    repeatTimer.stop()
    self.swipeGestureHandle = nil
    endAction()

    // action 手势结束后重置空格划动激活状态
    if item.action == .space, let actionHandler = actionHandler as? StandardKeyboardActionHandler, actionHandler.isSpaceDragGestureActive {
      actionHandler.isSpaceDragGestureActive = false
    }
  }

  func tryTriggerLongPressAfterDelay() {
    let date = Date.now
    longPressDate = date
    DispatchQueue.main.asyncAfter(deadline: .now() + longPressDelay) { [weak self] in
      guard let self = self else { return }
      guard self.longPressDate == date else { return }
      self.longPressAction()
    }
  }

  func tryTriggerRepeatAfterDelay() {
    let date = Date.now
    repeatDate = date
    DispatchQueue.main.asyncAfter(deadline: .now() + repeatDelay) { [weak self] in
      guard let self = self else { return }
      guard self.repeatDate == date else { return }
      self.repeatTimer.start(action: self.repeatAction)
    }
  }

  func tryHandleDrag(_ touch: UITouch, event: UIEvent?) {
    // dragStartLocation 在 touchesBegan 阶段设置值，在 touchesEnd/touchesCancel 阶段取消值
    guard let startLocation = dragStartLocation else { return }
    let currentPoint = touch.location(in: self)
    lastDragLocation = currentPoint

    // 豆包长按弹泡显示中：左右滑动只换选中项。
    if let callout = doubaoLongPressCallout {
      callout.updateSelection(at: touch.location(in: callout))
      return
    }

    /// 划动手势应在长按手势之前触发
    if let touchBeginTimestamp = touchBeginTimestamp, touch.timestamp - touchBeginTimestamp < longPressDelay {
      // 3.2.63：九宫格（中文/数字）与英文键盘彻底关划动识别——长按窗口内
      // 滑动不判定划动、不设 swipeGestureHandle，松手走正常 release，
      // bounds 内（或容差内）照常输入该键，手指带滑动不再漏键。
      // 长按之后的 dragAction（空格拖光标）走下面的路径，不受影响。
      if keyboardContext.keyboardType.isSwipeRecognitionDisabled {
        return
      }
      let distanceThreshold: CGFloat = keyboardContext.distanceThreshold // 划动距离的阈值
      let tangentThreshold: CGFloat = keyboardContext.tangentThreshold // 划动角度正切阈值

      let distanceY = currentPoint.y - startLocation.y
      let distanceX = currentPoint.x - startLocation.x

      // 两点距离
      let distance = sqrt(pow(distanceY, 2) + pow(distanceX, 2))

      // 轻扫的距离必须符合阈值要求
      if distance >= distanceThreshold {
        // Logger.statistics.debug("current point: \(currentPoint.debugDescription)")
        // Logger.statistics.debug("start point: \(startLocation.debugDescription)")

        // 检测如果当前处在空格划动状态下，则不触发划动手势
        if let actionHandler = actionHandler as? StandardKeyboardActionHandler, !actionHandler.isSpaceDragGestureActive {
          // 获取划动方向
          if let direction = SwipeDirection.direction(distanceX: distanceX, distanceY: distanceY, tangentThreshold: tangentThreshold) {
            // 生成划动手势处理函数，函数会在 touch 释放时触发
            swipeGestureHandle = { [weak self] in
              guard let self = self else { return }
              swipeAction(direction: direction)
            }
            return
          }
        }
      }
      return
    }
    // TODO: 其他划动处理
    swipeGestureHandle = nil
    dragAction(start: startLocation, current: currentPoint)
  }

  func handleReleaseInside() {
    updateShouldApplyReleaseAction()
    guard shouldApplyReleaseAction else { return }
    Logger.statistics.debug("inside release")
    releaseAction()
  }

  func handleReleaseOutside(_ currentPoint: CGPoint) {
    guard shouldApplyReleaseOutsize(for: currentPoint) else { return }
    handleReleaseInside()
  }

  // TODO: 手势结束处理
  func endAction() {
    Logger.statistics.debug("tryHandleRelease endAction()")
    calloutContext.action.endDragGesture()
    calloutContext.input.resetWithDelay()
    calloutContext.action.reset()
    resetGestureState()
  }

  func shouldApplyReleaseOutsize(for currentPoint: CGPoint) -> Bool {
    guard let _ = lastDragLocation else { return false }
    let rect = CGRect.releaseOutsideToleranceArea(for: bounds.size, tolerance: releaseOutsideTolerance)
    let isInsideRect = rect.contains(currentPoint)
    return isInsideRect
  }

  func updateShouldApplyReleaseAction() {
    let context = calloutContext.action
    shouldApplyReleaseAction = shouldApplyReleaseAction && !context.hasSelectedAction
  }

  func resetGestureState() {
    lastDragLocation = nil
    shouldApplyReleaseAction = true
  }

  func pressAction() {
    Logger.statistics.debug("pressAction()")
    actionHandler.handle(.press, on: item.action)
  }

  func doubleTapAction() {
    Logger.statistics.debug("doubleTapAction()")
    actionHandler.handle(.doubleTap, on: item.action)
  }

  func longPressAction() {
    if showDoubaoLongPressIfNeeded() { return }
    // 空格长按不需要应用 release
    shouldApplyReleaseAction = shouldApplyReleaseAction && item.action != .space
    Logger.statistics.debug("longPressAction()")
    actionHandler.handle(.longPress, on: item.action)
  }

  func releaseAction() {
    Logger.statistics.debug("releaseAction()")
    if let key = item.key {
      actionHandler.handle(.release, on: key)
    } else {
      actionHandler.handle(.release, on: item.action)
    }
  }

  func repeatAction() {
    Logger.statistics.debug("repeatAction()")
    actionHandler.handle(.repeatPress, on: item.action)
  }

  func dragAction(start: CGPoint, current: CGPoint) {
    Logger.statistics.debug("dragAction()")
    actionHandler.handleDrag(on: item.action, from: start, to: current)
  }

  func swipeAction(direction: SwipeDirection) {
    Logger.statistics.debug("swipeAction(), direction: \(direction.debugDescription)")
    switch direction {
    case .up:
      if let swipe = item.swipes.first(where: { $0.direction == .up }) {
        actionHandler.handle(.swipeUp(swipe), on: swipe.action)
      }
    case .down:
      if let swipe = item.swipes.first(where: { $0.direction == .down }) {
        actionHandler.handle(.swipeDown(swipe), on: swipe.action)
      }
    case .left:
      if let swipe = item.swipes.first(where: { $0.direction == .left }) {
        actionHandler.handle(.swipeLeft(swipe), on: swipe.action)
      }
    case .right:
      if let swipe = item.swipes.first(where: { $0.direction == .right }) {
        actionHandler.handle(.swipeRight(swipe), on: swipe.action)
      }
    }
  }

  /// 划动方向
  enum SwipeDirection: CustomDebugStringConvertible {
    case up
    case down
    case left
    case right

    public var debugDescription: String {
      switch self {
      case .up:
        return "up"
      case .down:
        return "down"
      case .left:
        return "left"
      case .right:
        return "right"
      }
    }

    /// 根据 x 轴 与 y 轴的划动距离判断划动的方向
    /// distanceX: x 轴划动距离, 用值的正负表划动的方向
    /// distanceY: Y 轴划动距离, 用值的正负表划动的方向
    ///
    ///              垂直向上
    ///                |
    ///          左上角 | 右上角
    ///                |
    ///   水平向左 -----|----- 水平向右
    ///                |
    ///          左下角 | 右下角
    ///                |
    ///              垂直向下
    ///
    /// distanceX == 0 && distanceY < 0 表示垂直向上划动
    /// distanceX == 0 && distanceY > 0 表示垂直向下划动
    /// distanceX > 0 && distanceY == 0 表示水平向右划动
    /// distanceX < 0 && distanceY == 0 表示水平向左划动
    /// distanceX > 0 && distanceY < 0 表示 右上角
    /// distanceX > 0 && distanceY > 0 表示 右下角
    /// distanceX < 0 && distanceY < 0 表示 左上角
    /// distanceX < 0 && distanceY > 0 表示 左下角
    public static func direction(distanceX: CGFloat, distanceY: CGFloat, tangentThreshold: CGFloat) -> SwipeDirection? {
      // 水平方向夹角 tan 值
      let tanHorizontalCorner = distanceX == .zero ? .zero : abs(distanceY) / abs(distanceX)

      // 垂直方向夹角 tan 值
      let tanVerticalCorner = distanceY == .zero ? .zero : abs(distanceX) / abs(distanceY)

      Logger.statistics.debug("tanHorizontalCorner: \(tanHorizontalCorner)")
      Logger.statistics.debug("tanVerticalCorner: \(tanVerticalCorner)")

      switch (distanceX, distanceY) {
      case (let x, let y) where x == 0 && y < 0: return .up
      case (let x, let y) where x == 0 && y > 0: return .down
      case (let x, let y) where x > 0 && y == 0: return .left
      case (let x, let y) where x < 0 && y == 0: return .right
      case (let x, let y) where x > 0 && y < 0: // 右上角
        if tanVerticalCorner <= tangentThreshold {
          return .up
        } else if tanHorizontalCorner <= tangentThreshold {
          return .right
        }
      case (let x, let y) where x > 0 && y > 0: // 右下角
        if tanVerticalCorner <= tangentThreshold {
          return .down
        } else if tanHorizontalCorner <= tangentThreshold {
          return .right
        }
      case (let x, let y) where x < 0 && y > 0: // 左下角
        if tanVerticalCorner <= tangentThreshold {
          return .down
        } else if tanHorizontalCorner <= tangentThreshold {
          return .left
        }
      case (let x, let y) where x < 0 && y < 0: // 左上角
        if tanVerticalCorner <= tangentThreshold {
          return .up
        } else if tanHorizontalCorner <= tangentThreshold {
          return .left
        }
      default:
        break
      }
      return nil
    }
  }
}

private extension CGRect {
  /// 此函数返回一个带填充的矩形，在该矩形中应应用外部释放。
  static func releaseOutsideToleranceArea(
    for size: CGSize,
    tolerance: Double) -> CGRect
  {
    let rect = CGRect(origin: .zero, size: size)
      .insetBy(dx: -size.width * tolerance, dy: -size.height * tolerance)
    return rect
  }
}

// MARK: - 豆包风格长按弹泡

extension KeyboardButton {
  /// 长按选项：字母键「大写 | 小写」，，。键「换行 | 。| ，」（英文「换行 | . | ,」）。不适用时为 nil。
  private var doubaoLongPressOptions: (options: [DoubaoLongPressCallout.Option], selected: Int)? {
    guard keyboardContext.isDoubaoStyleEnabled, keyboardContext.deviceType == .phone, !keyboardContext.isKeyboardFloating else { return nil }
    let type = keyboardContext.keyboardType
    // 九宫格（3.2.7，IMG_1434/1435）：字母键「小写… 大写… 数字」，默认选中第一个大写；@# 键「/ - _ @ # . 1」，默认选中 #。
    if type.isChineseNineGrid, case .chineseNineGrid(let symbol) = item.action {
      if let titles = KeyboardButton.doubaoNineGridLongPressTitles[symbol.char] {
        let selected = symbol.char == "@#" ? 4 : symbol.char.count
        let options: [DoubaoLongPressCallout.Option] = titles.map { DoubaoLongPressCallout.Option(title: $0, isWide: false) }
        return (options, selected)
      }
      return nil
    }
    guard type.isChinesePrimaryKeyboard || type.isAlphabetic else { return nil }
    guard case .character(let char) = item.action else { return nil }
    if char == "," {
      let chinese = type.isChinesePrimaryKeyboard && !rimeContext.asciiMode
      return ([.init(title: "换行", isWide: true), .init(title: chinese ? "。" : ".", isWide: false), .init(title: chinese ? "，" : ",", isWide: false)], 1)
    }
    guard char.count == 1, let first = char.first, first.isASCII, first.isLetter else { return nil }
    return ([.init(title: char.uppercased(), isWide: false), .init(title: char.lowercased(), isWide: false)], 0)
  }

  static let doubaoNineGridLongPressTitles: [String: [String]] = {
    var map: [String: [String]] = ["@#": ["/", "-", "_", "@", "#", ".", "1"]]
    for (letters, digit) in [("ABC", "2"), ("DEF", "3"), ("GHI", "4"), ("JKL", "5"), ("MNO", "6"), ("PQRS", "7"), ("TUV", "8"), ("WXYZ", "9")] {
      map[letters] = letters.lowercased().map { String($0) } + letters.map { String($0) } + [digit]
    }
    return map
  }()

  /// 九宫格长按横条的样式（无柄）；其余为 26 键弹泡。
  private var doubaoLongPressStyle: DoubaoLongPressCallout.Style {
    if keyboardContext.keyboardType.isChineseNineGrid, case .chineseNineGrid = item.action { return .strip }
    return .bubble
  }

  private var doubaoRootView: UIView? {
    var view: UIView? = superview
    while let current = view {
      if current is KeyboardRootView { return current }
      view = current.superview
    }
    return superview
  }

  /// 长按到时：显示弹泡，之后这次触摸只按弹泡选中项上屏。
  func showDoubaoLongPressIfNeeded() -> Bool {
    guard doubaoLongPressCallout == nil, let config = doubaoLongPressOptions, let root = doubaoRootView else { return false }
    removeInputCallout()
    let callout = DoubaoLongPressCallout(options: config.options, selectedIndex: config.selected, dark: keyboardContext.hasDarkColorScheme, style: doubaoLongPressStyle)
    let keyFrame = convert(buttonContentView.frame, to: root)
    let k = keyboardContext.doubaoPortraitWidth / 440
    let vs = DoubaoLayerMetrics.verticalScale(rowHeight: layoutConfig.rowHeight, portraitWidth: keyboardContext.doubaoPortraitWidth)
    callout.place(keyFrame: keyFrame, cornerRadius: normalButtonStyle.cornerRadius ?? 8.5, in: root.bounds, k: k, vs: vs)
    root.addSubview(callout)
    doubaoLongPressCallout = callout
    shouldApplyReleaseAction = false
    actionHandler.handle(.press, on: .character(""))
    return true
  }

  func removeDoubaoLongPress() {
    doubaoLongPressCallout?.removeFromSuperview()
    doubaoLongPressCallout = nil
  }

  /// 松手：上屏选中项。
  func commitDoubaoLongPress(cancelled: Bool) {
    guard let callout = doubaoLongPressCallout else { return }
    removeDoubaoLongPress()
    guard !cancelled, callout.selectedIndex < callout.options.count else { return }
    let title = callout.options[callout.selectedIndex].title
    let proxy = keyboardContext.textDocumentProxy
    // 九宫格横条：选中项直接上屏；正在组字时先把首选上屏（估值：豆包这里的组字行为没有参考图）。
    if case .chineseNineGrid = item.action {
      if !rimeContext.userInputKey.isEmpty {
        if let first = rimeContext.suggestions.first { proxy.insertText(first.title) }
        rimeContext.reset()
      }
      proxy.insertText(title)
      return
    }
    switch title {
    case "换行":
      if !rimeContext.userInputKey.isEmpty {
        proxy.insertText(rimeContext.userInputKey)
        rimeContext.reset()
      }
      proxy.insertText("\n")
    case "。", ".":
      actionHandler.handle(.release, on: .character("."))
    case "，", ",":
      releaseAction()
    default:
      if title == title.lowercased() {
        releaseAction()
      } else {
        // 大写字母直接上屏（不进拼音组字）；正在组字时先把首选上屏。
        if let first = rimeContext.suggestions.first, !rimeContext.userInputKey.isEmpty {
          proxy.insertText(first.title)
          rimeContext.reset()
        }
        proxy.insertText(title)
      }
    }
  }
}
