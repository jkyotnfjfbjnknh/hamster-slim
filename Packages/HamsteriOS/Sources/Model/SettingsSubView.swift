//
//  File.swift
//
//
//  Created by morse on 2023/7/7.
//

import Foundation

/// 主页设置子页面
public enum SettingsSubView: String {
  /// 输入方案页面
  case inputSchema

  /// 文件管理页面
  case finder
  
  /// 键盘设置页面
  case keyboardSettings

  /// 常用语页面
  case customPhrase

  /// 精简偏好设置页面
  case simplePreferences
  
  /// 键盘配色页面
  case colorSchema
  
  /// 反馈设置页面
  case feedback
  
  /// 备份页面
  case backup
  
  /// RIME 页面
  case rime
  
  /// 关于页面
  case about

  /// 主页面
  case main

  // 3.2.5 仿豆包设置页新增的页面（URL 路径名同 rawValue，可直达）
  /// 键盘类型
  case keyboardType
  /// 布局与显示
  case layoutDisplay
  /// 模糊拼音
  case fuzzyPinyin
  /// 输入推荐
  case inputRecommend
  /// 快捷格式输入
  case quickFormat
  /// 词库管理
  case dictionary
  /// 输入模式与信息保护
  case privacyMode
  /// 系统权限设置
  case systemPermission
  /// 调试选项
  case debugOptions
  /// 词库更新（3.2.15，用户自填地址）
  case dictUpdate
  /// 粘贴板提示（3.2.37，引导去系统设置允许粘贴）
  case pasteboardHint
  /// AI 润色（3.2.43，用户自填 Workers 地址）
  case aiPolish


  /// 空页面
  case none
}
