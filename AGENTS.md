# Project Memory & Guidelines (`question-tools`)

> 本文件作为项目级长期记忆与开发规范，供 AI 助手与开发者共同维护。随着项目演进，请在架构、目录结构、构建命令或约定发生变化时同步更新本文件。

## 1. 工作协同与上下文管理规范（必须遵守）

1. **计划先行、实时回填**：所有功能开发与改动必须对照根目录的 [DEVELOPMENT_PLAN.md](./DEVELOPMENT_PLAN.md) 执行；每开始或完成一个任务节点、做出技术决策、或遇到阻塞问题时，**必须实时更新 `DEVELOPMENT_PLAN.md`**（状态勾选、当前进度看板、上下文回填日志）。
2. **问题及时沟通**：遇到需求歧义、macOS 权限/系统限制、体验冲突（如交互副作用）或架构权衡时，先与用户同步并确认，不擅自做高风险假设。
3. **跨会话上下文连续性**：新会话开始前先阅读本文件与 `DEVELOPMENT_PLAN.md` 的「当前状态看板」与「进度回填日志」，避免重复沟通。

## 2. 产品定位与已确认核心需求

本项目是一款 **非侵入式 macOS 学习辅助工具**（Phase 1：macOS 原生桌面端；Phase 2：Chrome 浏览器插件协同）：

* **触发机制**：支持多种触发方式独立开关或同时生效：① **免按键鼠标轨迹手势**（左右键都不按下，直接移动鼠标/触控板画圆 ○ / 五角星 ☆ / 三角形 △ / Z字，macOS 全局与 Chrome 插件双端同步，Chrome 端自动按手势中心「圈哪道解哪道」，设置页内置试画练习板）；② **同位置连点**（默认鼠标左键同一位置连点 3 次，支持自定义按键、次数 `N`、容差半径与时间窗口）。
* **题目范围**：以客观题（单选、多选、判断）为主，兼顾简答题；**不含图片类题目**（纯文字内容）。
* **识别链路**：
  * **Phase 1（macOS 本地闭环）**：截屏（`ScreenCaptureKit`，默认当前活跃窗口，可切换全屏/框选区域）→ Apple `Vision` 离线 OCR → Rust 核心清洗去重 → 调用用户配置的 OpenAI 兼容 AI 模型（如 DeepSeek）获取参考结论与解析。
  * **Phase 2（Chrome 插件）**：在 Chrome 内学习时**优先读取网页 DOM 文本**，遇到图片 / Canvas / PDF 等无法直接取文本的场景自动回退 OCR；通过本地通信接入 macOS App / Rust 核心。
* **静默展示（不打断学习）**：
  * **隐藏 Dock 图标，纯顶部菜单栏（Menu Bar）管理与三风格极简展示**：通过 `LSUIElement` + `.accessory` 彻底隐藏 Dock 图标，主窗口关闭后自动后台常驻；顶部菜单栏识别中为单色平滑转圈动画，支持在「**趣味单色矢量手势**（待机握拳、1~5 指对应选项/对错、多选并排显示）」「**圆形扇区**（单个圆按选项顺时针均分，选哪个区域就绿亮哪个区域，如 `AD` 同圆绿亮 1、4 两区；判断正确=全绿满圆、错误=绿半圆）」「**极简数字**（待机 `0`、`ABCD → 1234` 组合、判断 `对/错 → 1/2`）」间一键切换，简答显示核心词；支持自定义 JPG / PNG 图片作为待机/暂停图标；点击图标下拉菜单仅保留「设置…」一项，其余管理操作均在设置主窗口内完成。
  * **MacBook 刘海屏专属周围微光动效**：精准贴合 M 系列 MacBook 物理刘海（透明点击穿透、不抢焦点、全屏可见）；识别中沿刘海 U 型边缘流畅往返微光，出结果时刘海底部均分 4 段微光灯按位点亮（判断均分 2 段：正确=亮左边、错误=亮右边），简答题在刘海下方灵动岛式微展核心词；支持开关与自动淡出时长调节。
  * **Chrome 网页右键菜单与角标实时展示**：安装 Chrome 插件后，多题页面支持精准「点哪道解哪道」；识别完成后扩展角标与网页右键菜单毫秒级实时同步，右击网页可直接查看已识别题目、参考答案与解析摘要。
  * **历史与详细解析**：完整解析与知识点持久化保存在本地，用户主动点击顶部菜单栏图标时再展开复盘。

## 3. 技术架构决策

采用 **Rust 核心 + SwiftUI 原生界面 + UniFFI 桥接** 的混合架构（Phase 2 增加 Manifest V3 Chrome 插件）：

* **核心层（Rust：`core/`）**
  * 领域模型、配置管理、Prompt 拼装、结构化结果解析（拆分极简结论 `short_answer` 与完整解析 `explanation`）。
  * 题目文本清洗、归一化哈希去重与本地缓存（避免同题重复调用 AI）。
  * OpenAI 兼容协议 HTTP 客户端（支持自定义 Base URL / Model / API Key / 超时与重试，适配 DeepSeek 等）。
  * SQLite 本地历史记录与错题收藏存储。
  * Phase 2：本地轻量 HTTP/WebSocket 服务供 Chrome 插件通信。
* **UI 与系统集成层（Swift / SwiftUI / AppKit：`app/`）**
  * macOS 原生界面（设置页、历史解析复盘页、权限引导页）。
  * 全局鼠标同位置连点监听（`NSEvent` / `CGEventTap`）。
  * 屏幕采集（`ScreenCaptureKit`）与离线 OCR（Apple `Vision` `VNRecognizeTextRequest`）。
  * `NSStatusItem` 顶部菜单栏专属状态图标与完整管理下拉菜单（隐藏 Dock 图标 `LSUIElement` + `.accessory`，主窗口独立托管、关闭隐藏至菜单栏）。
  * API Key 安全存储（macOS `Keychain`）。
* **桥接层（Rust ↔ Swift FFI）**
  * **确定选用 `UniFFI`**（通过 workspace 内 `uniffi-bindgen` 生成 Swift 绑定与 C modulemap，避免手写裸指针胶水代码，原生支持复杂结构体、枚举、错误类型与异步调用）。

## 4. 职责边界原则

1. **逻辑下沉到 Rust**：与 UI 渲染和 macOS 私有系统框架无关的业务规则、网络请求、解析、去重缓存、存储一律放 Rust，并编写单元测试。
2. **系统能力与体验交给 Swift / SwiftUI**：屏幕采集、Apple Vision OCR、全局事件监听、Dock/Menu Bar 渲染、Keychain、权限引导及原生交互放在 Swift 侧。
3. **接口契约清晰**：通过 UniFFI 暴露粗粒度、强类型的命令与数据结构，避免跨 FFI 频繁传递细粒度 UI 状态。

## 5. 开发环境与仓库规划

* **当前验证环境**：macOS 15.7.3 (`arm64`) / Xcode 26.2 / Swift 6.2.3 / Rust 1.94.0
* **最低目标系统**：macOS 14.0+（Sonoma，原生支持现代化 `ScreenCaptureKit`、`SwiftUI` 与 `Vision`）
* **规划目录结构**：
  ```text
  question-tools/
  ├── AGENTS.md                 # 项目长期记忆与开发规范
  ├── DEVELOPMENT_PLAN.md       # 实时维护的开发计划表与上下文日志
  ├── core/                     # Rust Workspace（核心业务逻辑 + UniFFI 绑定生成）
  ├── app/                      # SwiftPM / SwiftUI macOS 原生应用
  ├── scripts/                  # Rust 构建、UniFFI 生成与 .app 打包脚本
  └── extension/                # (Phase 2) Chrome Manifest V3 插件
  ```
* **构建与测试命令**：
  * Rust 核心单元测试：`cd core && cargo test`
  * 仅重建 Rust 核心并同步 UniFFI Swift 绑定：`./scripts/build-rust.sh [debug|release]`
  * 一键构建完整 macOS 应用（`build/QuestionTools.app`）：`./scripts/build-app.sh [debug|release]`
  * 一键构建 Release 安装镜像（含内置 Chrome 扩展，`build/QuestionTools-<ver>-arm64.dmg`）：`./scripts/build-dmg.sh [version]`
  * Swift ↔ Rust UniFFI 集成测试：`cd app && swift test`
  * 启动本地打包应用：`open build/QuestionTools.app`
  * 加载 Chrome 插件：`chrome://extensions/` 开启开发者模式 → 加载已解压的扩展程序 → 选择 `extension/` 目录（默认连接 `127.0.0.1:17653`，Token 在 macOS App 设置页一键复制）
