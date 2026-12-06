//
//  KeyTapHaptics.swift
//
//  按键触感（3.2.4）：
//  - 生成器提前 prepare()：键盘出现时、手指按下时预热，每次触发后立刻再 prepare，
//    连续打字时 Taptic Engine 一直处于就绪状态，第一下不拖沓。
//  - 默认轻而脆（rigid 冲击、强度 0.8），五档强度（0–4）。
//  - 删除 / 空格 / 回车手感略有区别；长按连续删除更轻。
//  - 仍然在按下（touch-down，.press 手势）时触发。
//  - 第三方键盘必须在系统设置里打开「允许完全访问」才会震动（iOS 限制）。
//

import UIKit

public final class KeyTapHaptics {
  public static let shared = KeyTapHaptics()

  /// 按键种类：决定用哪种冲击和相对强度
  public enum Kind {
    case character
    case delete
    case deleteRepeat
    case space
    case returnKey
    case longPress
  }

  private init() {}

  /// 是否开启（配置里的「触感反馈」）
  public private(set) var isEnabled = false

  /// 强度档位 0–4（配置 hapticFeedbackIntensity，默认 3）
  public private(set) var level = 3

  // 懒创建：关着触感时不创建生成器
  private lazy var rigid = UIImpactFeedbackGenerator(style: .rigid)
  private lazy var light = UIImpactFeedbackGenerator(style: .light)
  private lazy var medium = UIImpactFeedbackGenerator(style: .medium)

  /// 五档基础强度（字符键）：很轻 / 轻 / 适中 / 标准（默认）/ 强
  private static let baseIntensity: [CGFloat] = [0.35, 0.5, 0.65, 0.8, 1.0]

  public func configure(enabled: Bool, level: Int) {
    isEnabled = enabled
    self.level = min(max(level, 0), Self.baseIntensity.count - 1)
    if enabled { prepare() }
  }

  /// 预热（键盘出现、手指按下时调用）。必须在主线程。
  public func prepare() {
    guard isEnabled else { return }
    rigid.prepare()
    light.prepare()
    medium.prepare()
  }

  public func fire(_ kind: Kind) {
    guard isEnabled else { return }
    let base = Self.baseIntensity[level]
    let generator: UIImpactFeedbackGenerator
    let intensity: CGFloat
    switch kind {
    case .character:
      generator = rigid; intensity = base
    case .delete:
      // 略厚一点：light 冲击，强度稍高
      generator = light; intensity = base * 1.1
    case .deleteRepeat:
      // 连续删除：明显更轻
      generator = light; intensity = base * 0.5
    case .space:
      // 宽键：更柔一点
      generator = light; intensity = base * 0.95
    case .returnKey:
      // 回车：更实一点
      generator = medium; intensity = base * 0.85
    case .longPress:
      generator = light; intensity = base * 0.8
    }
    generator.impactOccurred(intensity: min(max(intensity, 0.1), 1.0))
    // 触发后立即重新预热，下一次按键不用等引擎唤醒
    generator.prepare()
  }

  /// 按手势和动作选择种类并触发
  public func fire(for gesture: KeyboardGesture, on action: KeyboardAction) {
    guard isEnabled else { return }
    switch gesture {
    case .repeatPress:
      fire(action == .backspace ? .deleteRepeat : .character)
    case .longPress:
      fire(.longPress)
    default:
      switch action {
      case .backspace: fire(.delete)
      case .space: fire(.space)
      case .primary: fire(.returnKey)
      default: fire(.character)
      }
    }
  }
}
