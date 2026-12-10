# QuestionTools

一款面向 macOS（Apple Silicon / macOS 14+）的**非侵入式学习辅助工具**，采用 **Rust 核心 + SwiftUI 原生界面 + UniFFI 桥接 + Chrome Manifest V3 插件** 架构。

支持在任意学习窗口（浏览器、PDF、电子书、题库软件等）通过**同位置连续点击**静默识别纯文字题目（单选、多选、判断、简答），调用用户自定义配置的 OpenAI 兼容模型（如 DeepSeek、OpenAI、Ollama 等）生成极简参考结论与完整解析。应用**隐藏 Dock 图标**，以**顶部菜单栏专属图标**静默常驻管理与展示，并实时同步至 **Chrome 网页右键菜单**与扩展角标，最大程度不打断学习节奏。

---

## 核心特性

* **多类型无打断触发（支持同时启用）**：
  * **免按键鼠标轨迹手势（零点击副作用）**：左右键都不按下，直接移动鼠标/触控板**画圆 ○**、**画五角星 ☆**、**画三角形 △** 或 **画 Z 字**即可触发（支持自由多选与尺寸/时长调节，设置页内置免按键试画练习板；在 Chrome 多题页里免按键画圆圈住哪道题就自动解哪道题）。
  * **同位置连点触发**：默认「鼠标左键在同一位置连点 3 次」，可自由配置按键、连点次数、容差半径、时间窗口与冷却时间，随时一键暂停/恢复。
* **双端智能采集与防冲突协同**：
  * **Chrome 浏览器内（支持多题页「点哪道解哪道」）**：优先直接提取所点击单题的网页 DOM 文本（自动识别多题列表边界、兼容判断题/简答题/自定义单选框、点在题旁空白处按坐标就近匹配、右键重算锁定右击题目）；遇到 PDF、Canvas、图片题或 DOM 稀疏页面自动回退截屏交给本地 Apple Vision OCR。
  * **其他桌面应用**：通过 `ScreenCaptureKit` 无闪烁截取当前活跃窗口（支持切换全屏 / 自定义框选区域），结合 macOS 原生 **Apple Vision** 离线中英文 OCR 与自然阅读顺序重组。
  * **防重复请求**：Chrome 在前台且插件在线时自动由插件接管，非浏览器窗口或受限页面由 macOS 客户端无缝兜底。
* **多通道静默展示**：
  * **纯顶部菜单栏管理与三风格极简展示（隐藏 Dock 图标）**：通过 `LSUIElement` 彻底隐藏 Dock 图标，关闭主窗口后静默常驻后台；识别中展示平滑单色转圈动画，支持在「**趣味手势**（握拳待机、1~5 指对应选项/对错、多选并排）」「**圆形扇区**（单个圆按选项顺时针均分，选哪个区就绿亮哪个区，如 `AD` 同圆亮 1/4 区；判断正确=全绿满圆、错误=绿半圆）」「**极简数字**（待机 `0`、`ABCD → 1234` 组合、判断 `对/错 → 1/2`）」之间一键切换，点击即可展开完整答案、解析摘要与全部管理功能。
  * **MacBook 刘海屏专属微光动效**：精准贴合 M 系列 MacBook 物理刘海（透明点击穿透、不抢焦点、全屏可见）：识别中沿刘海 U 型边缘呈现平滑流光；出结果时在刘海正下方均分 4 段微光灯按位点亮（判断正确=整条满亮、错误=半段点亮）；简答题在刘海下方灵动岛式微展核心词；支持自由开关、自动淡出时长调节，以及**自定义高亮主题色**（同步作用于圆形扇区与刘海微光）。
  * **Chrome 网页右键菜单实时同步**：通过本地长轮询（`GET /v1/events/wait`）毫秒级同步扩展图标角标与网页右键菜单；识别完成后右击网页即可直接查看参考答案、完整题目与解析摘要，支持一键复制或跳过缓存重算。
* **多模型容灾降级与本地缓存**：
  * 兼容 OpenAI Chat Completions 协议，支持配置**多个 AI 模型并按优先级自动降级**（如主力 DeepSeek 失败或超时自动切换至 OpenAI / 本地 Ollama 等备选模型）；每个模型独立加密保存 Keychain API Key、独立测试连通性与排序。
  * 忽略标点与空白抖动的 SHA-256 同题去重缓存，同题秒出结果不重复消耗 Token。
  * 本地 SQLite 持久化历史记录与错题收藏库，支持关键词搜索、收藏筛选、单条删除与保留收藏清空。
* **隐私与安全**：
  * API Key 仅加密存储在 **macOS Keychain** 中，绝不明文落盘。
  * 本地 Chrome 桥接服务严格绑定 `127.0.0.1` 并强制校验自动生成的本地 Token（`X-QT-Token`）。

---

## 技术架构

```text
question-tools/
├── core/                         # Rust Workspace（核心业务逻辑 + UniFFI 绑定生成）
│   ├── question-tools-core/      # 配置管理、OCR 清洗与哈希去重、OpenAI 兼容客户端、SQLite 历史库、本地 HTTP 桥接服务
│   └── uniffi-bindgen/           # 内建 UniFFI Swift 绑定生成工具
├── app/                          # SwiftPM / SwiftUI macOS 原生应用
│   ├── Sources/QuestionToolsApp/ # ScreenCaptureKit、Apple Vision OCR、全局连点监听、纯菜单栏图标与管理、Keychain、设置与历史界面
│   ├── Sources/QuestionToolsKit/ # 可单测纯 Swift 模块（连点状态机、OCR 排版整理）
│   └── Tests/                    # Swift ↔ Rust UniFFI 与核心逻辑集成测试
├── extension/                    # Chrome Manifest V3 协同插件（零构建依赖，直接加载）
├── scripts/                      # Rust 构建、.app 打包与 Release .dmg 镜像生成脚本
├── AGENTS.md                     # 项目长期记忆与开发规范
└── DEVELOPMENT_PLAN.md           # 开发计划表与迭代回填日志
```

---

## 快速开始

### 1. 环境要求（从源码构建）
* macOS 14.0+（已在 macOS 15.7.3 `arm64` 验证）
* Xcode / Swift 5.10+
* Rust toolchain（`rustc` / `cargo`）

### 2. 一键构建与运行

```bash
# 1) 构建本地 Debug 版 macOS 应用（产物：build/QuestionTools.app）
./scripts/build-app.sh debug

# 启动应用
open build/QuestionTools.app

# 2) 构建 Release 版安装包（内置 App 图标与 Chrome 插件，产物：build/QuestionTools-0.1.0-arm64.dmg）
./scripts/build-dmg.sh 0.1.0
```

### 3. 运行测试

```bash
# Rust 核心单元测试（配置、去重缓存、Mock OpenAI 客户端、SQLite、本地 HTTP 桥接与实时长轮询）
cd core && cargo test

# Swift 单元测试（UniFFI 跨语言调用、连点状态机、OCR 阅读顺序排版）
cd app && swift test
```

---

## 安装与配置指南

### macOS 客户端首次配置
1. 如通过 `.dmg` 拷贝到另一台未公证的 Mac 首次打开遇到 Gatekeeper 拦截，可在「系统设置 → 隐私与安全性」点击「仍要打开」，或在终端执行一次：
   ```bash
   xattr -dr com.apple.quarantine /Applications/QuestionTools.app
   ```
2. 打开应用进入「**配置与权限**」：
   * 授予 **辅助功能（Accessibility）** 与 **屏幕录制（Screen Recording）** 权限；
   * 填写 AI 模型的 Base URL、模型名称与 API Key（例如 DeepSeek：`https://api.deepseek.com` / `deepseek-chat`），点击「**测试连通性**」并「**保存配置**」。

### Chrome 浏览器插件安装
1. 在 macOS 应用「**配置与权限 → Chrome 浏览器插件协同**」点击「**导出并打开 Chrome 插件目录**」（或直接使用仓库中的 `extension/` 目录）。
2. 在 Chrome 打开 `chrome://extensions/`，开启右上角「**开发者模式**」。
3. 点击「**加载已解压的扩展程序**」，选择插件目录。
4. 点击 macOS 应用设置页的「**复制 Token**」，打开 Chrome 工具栏插件弹窗粘贴 Token 并点击「**保存并连接**」即可完成配对。

---

## License

MIT
