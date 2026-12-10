# 开发计划表与上下文管理（`question-tools`）

> 本文档为 `question-tools` 的实时开发计划表与跨会话上下文日志。每完成一个任务、做出一项决策或遇到问题，均须第一时间回填更新。

---

## 一、当前状态看板

| 字段 | 当前值 |
| :--- | :--- |
| **当前阶段** | 全部开发与体验增强完成（多类型触发含免按键画圆/五角星/三角形/Z字 + 刘海屏微光 + 自定义主题色 + 多 AI 降级 + 5 Tab） |
| **进行中任务** | 无 |
| **已完成进度** | 30 / 30 有效任务全部完成 |
| **当前阻塞/待确认** | 无 |
| **最后更新时间** | 2026-12-10 16:45 |

---

## 二、已确认需求与关键决策（Decision Log）

| 编号 | 决策项 | 已确认结论 | 确认日期 |
| :--- | :--- | :--- | :--- |
| D1 | 桌面端技术栈 | Rust 核心 + SwiftUI 原生界面 + `UniFFI` 自动桥接 | 2026-12-10 |
| D2 | 触发方式（MVP） | 可配置触发，默认「**鼠标左键同一位置连点 3 次**」（支持配置按键、次数 `N`、位置容差与时间窗口） | 2026-12-10 |
| D3 | 支持题型 | 以选择题（单选、多选、判断）为主，兼顾简答题；**不含带图题目** | 2026-12-10 |
| D4 | 展示方式 | 1) **隐藏 macOS Dock 图标**（纯菜单栏后台常驻 `LSUIElement`），在**顶部菜单栏（Menu Bar）**以专属图标 + 简洁答案文字同步展示（待机仅显示极简图标，识别中/出结果/异常动态变色并显示答案与简答要点），点击图标进行全部管理操作；2) Chrome 网页右键菜单与扩展图标角标实时显示已识别题目与答案（`T2.5`/`T2.7`）；3) 详细解析静默落盘，从菜单栏点击展开复盘（原 Dock 图标显示与悬浮提示均已按需取消） | 2026-12-10 |
| D5 | 阶段优先级 | 先跑通 **Phase 1：macOS App 本地完整闭环**（触发 → 截屏 → OCR → DeepSeek → Dock & Menu Bar + 悬浮校验 + 历史解析）；**Phase 2** 再做 Chrome 插件 | 2026-12-10 |
| D6 | Chrome 插件策略（Phase 2） | 优先读取网页 DOM 文本（更快更准），遇到图片 / Canvas / PDF 自动回退 OCR | 2026-12-10 |
| D7 | OCR 与截屏方案 | 截屏默认**当前活跃窗口**（可切换全屏/框选区域）；OCR 使用 macOS 原生 Apple `Vision`（`VNRecognizeTextRequest`），免费、离线、中英文精度高 | 2026-12-10 |
| D8 | AI 接入规范 | OpenAI 兼容协议（自定义 Base URL / API Key / Model，默认示例适配 DeepSeek），Key 存入 macOS Keychain | 2026-12-10 |

---

## 三、分阶段开发计划表

状态图例：`[ ] 待开始` ｜ `[/] 进行中` ｜ `[x] 已完成` ｜ `[!] 阻塞/待确认`

### Phase 0：文档建档与工程脚手架

| 任务ID | 状态 | 所属层 | 任务内容 | 验收标准 | 备注 / 回填 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **T0.1** | `[x]` | Docs | 需求梳理、架构决策落盘，创建 `AGENTS.md` 与 `DEVELOPMENT_PLAN.md` | 文档清晰完整并经用户审阅 | 2026-12-10 已完成初版 |
| **T0.2** | `[x]` | Infra | 初始化 Git 仓库、`.gitignore` 与标准目录结构（`core/`、`app/`、`scripts/`） | `git status` 干净，目录结构就绪 | 2026-12-10 已完成 |
| **T0.3** | `[x]` | Rust / FFI | 搭建 `core/` Rust Workspace 与 `UniFFI` 绑定生成流程（含内建 `uniffi-bindgen`） | 一键脚本生成 Swift 绑定与静态库，Rust 单测通过 | 2026-12-10 已完成（`cargo test` 2/2 通过） |
| **T0.4** | `[x]` | SwiftUI | 搭建 `app/` SwiftUI macOS 工程骨架与 `.app` 打包脚本，成功调用 Rust FFI 示例方法 | 编译产出 `QuestionTools.app`，启动后同时可见 Dock 与 Menu Bar 图标 | 2026-12-10 已完成（`build/QuestionTools.app` 打包成功，`swift test` 2/2 通过） |

---

### Phase 1：macOS 本地完整闭环（MVP）

#### M1：权限引导与触发器（Swift 层）

| 任务ID | 状态 | 所属层 | 任务内容 | 验收标准 | 备注 / 回填 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **T1.1** | `[x]` | Swift | 权限检测与引导模块（屏幕录制 Screen Recording + 辅助功能 Accessibility / 输入监控） | 准确检测权限状态，一键跳转对应系统设置面板，缺失时友好提示 | 2026-12-10 已完成（`PermissionsManager.swift`） |
| **T1.2** | `[x]` | Swift | 全局鼠标同位置连点触发器（可配置连点次数 `N`、半径容差 px、时间窗口 ms、按键类型与防抖冷却） | 在任意其他应用同位置连点 `N` 次稳定触发识别事件；移动超阈值或超时自动重置 | 2026-12-10 已完成（`TriggerConfig.swift` + `MouseTriggerMonitor.swift`，单测 4/4 通过） |

#### M2：屏幕采集与离线 OCR（Swift 层）

| 任务ID | 状态 | 所属层 | 任务内容 | 验收标准 | 备注 / 回填 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **T1.3** | `[x]` | Swift | 基于 `ScreenCaptureKit` 实现屏幕采集（支持当前活跃窗口 / 全屏 / 自定义框选区域） | 触发后 300ms 内完成清晰截屏且不闪烁、不抢当前窗口焦点 | 2026-12-10 已完成（`ScreenCaptureService.swift` + `RegionSelectorWindow.swift`） |
| **T1.4** | `[x]` | Swift | 基于 Apple `Vision` (`VNRecognizeTextRequest`) 实现中英文离线 OCR 与按阅读顺序排版 | 能准确提取常见中文/英文题干与选项文本，按从上到下、从左到右输出 | 2026-12-10 已完成（`VisionOCRService.swift` + `OCRLayoutFormatter.swift`，单测通过） |

#### M3：核心业务、AI 推理与本地存储（Rust 层）

| 任务ID | 状态 | 所属层 | 任务内容 | 验收标准 | 备注 / 回填 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **T1.5** | `[x]` | Rust + Swift | 应用配置模型持久化（JSON）与 API Key Keychain 安全存取桥接 | 重启应用配置保留；API Key 不明文写入普通配置文件 | 2026-12-10 已完成（`config_store.rs` + `KeychainStore.swift`） |
| **T1.6** | `[x]` | Rust | OCR 文本清洗、题干/选项预处理、归一化哈希去重与本地结果缓存 | 同一题目连续触发直接命中缓存，避免重复消耗 AI Token（支持强制重试） | 2026-12-10 已完成（`ocr_clean.rs` + `engine.rs`，单测通过） |
| **T1.7** | `[x]` | Rust | OpenAI 兼容 HTTP 客户端（支持 DeepSeek 等自定义 URL/Model/Key/Prompt/超时）与结构化输出解析 | 稳定解析 `question_type`、`short_answer`、`explanation`；异常时返回明确错误码 | 2026-12-10 已完成（`ai_client.rs`，兼容 `<think>` 与 Markdown JSON，Mock HTTP 单测通过） |
| **T1.8** | `[x]` | Rust | SQLite 本地历史记录与解析库（新增、分页查询、关键词搜索、收藏错题、删除/清空） | 历史记录落盘可靠，Rust 单元测试覆盖核心 CRUD | 2026-12-10 已完成（`storage.rs` bundled SQLite，单测通过） |

#### M4：静默展示与原生 UI（SwiftUI / AppKit 层）

| 任务ID | 状态 | 所属层 | 任务内容 | 验收标准 | 备注 / 回填 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **T1.9** | `[x]` | Swift / AppKit | `NSDockTile` 动态重绘引擎（支持待机、识别中动画/指示、大号高对比度答案 `A`/`ABD`/`✓`/`✗`/`简`或核心词、失败状态） | 不抢焦点实时更新整个 Dock 图标，大号字体清晰易读 | 2026-12-10 已完成（`DockIconRenderer.swift`） |
| **T1.9b** | `[-]` | Swift / AppKit | ~~Dock 图标 & 菜单栏悬浮 OCR 完整题目校验浮窗~~ | ~~已取消~~ | 2026-12-10 按用户要求取消并移除 `DockHoverPreviewController.swift` 及相关配置项 |
| **T1.10** | `[x]` | Swift / SwiftUI | 顶部菜单栏（Menu Bar）同步展示与快捷下拉菜单（显示最新结论、摘要解析、暂停/恢复触发、打开主窗口/设置） | 与 Dock 状态严格实时同步；Dock 自动隐藏时仍可无干扰查看 | 2026-12-10 已完成（`AppDelegate.swift` 动态菜单 + 同步标题） |
| **T1.11** | `[x]` | SwiftUI | 设置界面（AI 模型配置与连通性测试、触发参数配置、采集模式、Dock/Menu Bar 样式配置） | 所有配置即时生效，提供「测试连接」验证 DeepSeek 等模型可用性 | 2026-12-10 已完成（`SettingsView.swift`，含 DeepSeek/OpenAI/Ollama 预设） |
| **T1.12** | `[x]` | SwiftUI | 历史记录与完整解析复盘窗口（列表 + 详情 + 原 OCR 文本 + 搜索/收藏） | 默认静默不弹出；点击 Dock 图标或菜单栏项时展示完整解析 | 2026-12-10 已完成（`HistoryReviewView.swift`） |

#### M5：联调、测试与验证

| 任务ID | 状态 | 所属层 | 任务内容 | 验收标准 | 备注 / 回填 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **T1.13** | `[x]` | Rust + Swift | Rust 单元测试 + macOS 真机端到端闭环验证（连点触发 → 截屏 → OCR → DeepSeek → Dock/Menu Bar → 历史复盘） | 核心链路全通，无明显内存泄漏、焦点抢占或 UI 卡顿 | 2026-12-10 用户真机验证满意，Phase 1 闭环达成 |

---

### Phase 2：Chrome 浏览器插件协同（MVP 完成后启动）

| 任务ID | 状态 | 所属层 | 任务内容 | 验收标准 | 备注 / 回填 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **T2.1** | `[x]` | Rust | 本地轻量 HTTP/WebSocket 服务（监听 `127.0.0.1` + 本地 Token 鉴权），暴露题目识别接口 | 仅允许本机访问，与 macOS 主程序共享去重缓存、AI 引擎与 Dock/Menu Bar 状态 | 2026-12-10 已完成（`local_bridge.rs` + `BridgeDelegate`，单测通过） |
| **T2.2** | `[x]` | Extension | Chrome Manifest V3 插件工程骨架（Popup 状态、开关、本地服务连接状态） | Chrome 加载开发者扩展后可成功握手连接本地 App | 2026-12-10 已完成（`extension/` MV3，含图标与 Popup） |
| **T2.3** | `[x]` | Extension | 网页内容提取器（优先读取 DOM 文字；遇到图片/Canvas/PDF 自动回退截图交给本地 OCR） | 文本网页直接提取免 OCR；Canvas/PDF 页面自动降级 OCR 正常出结果 | 2026-12-10 已完成（`extension/content.js` + `background.js` + `VisionOCRService` 同步回退） |
| **T2.4** | `[x]` | Full Stack | 双端防冲突协同（Chrome 活跃时插件优先处理，其他应用由 macOS 屏幕采集接管） | Chrome 内触发不会导致插件与系统截屏重复请求两次 AI | 2026-12-10 已完成（350ms Chrome 优先让位窗口 + 受限页自动兜底截屏） |
| **T2.5** | `[x]` | Extension | 网页右键菜单（`contextMenus`）展示已识别题目与参考答案（仅在插件启用且识别完成后显示，一级菜单直接展示答案+题干预览，子菜单分行展示完整题目、答案与解析摘要，支持复制与重算） | 题目识别完成后在网页任意位置右击，菜单直接显示答案与题目，无弹窗打断 | 2026-12-10 已完成并验证（`manifest.json` + `background.js` + `content.js`） |
| **T2.6** | `[x]` | Release | macOS `arm64` Release `.dmg` 安装包（内置 `AppIcon.icns`、`chrome-extension/` 资源、App 内一键导出并在 Finder 打开插件目录、`Applications` 软链与 `安装说明.txt`） | 产出可直接拷贝到另一台 M 系列 Mac 安装的 `.dmg` 镜像并挂载验包通过 | 2026-12-10 已完成（产出 `build/QuestionTools-0.1.0-arm64.dmg`，仅 3.7 MB，`codesign --verify` 严格校验通过） |
| **T2.7** | `[x]` | Full Stack | 修复 Chrome 插件右键菜单与图标角标非实时同步 Bug（Rust 增加单调版本号 `revision` + `GET /v1/events/wait` 长轮询推送；macOS 端触发/完成/异常实时广播；Chrome 插件统一 `applyRealtimeState` 同步刷新角标与右键菜单） | 无论在 Chrome 还是 macOS 端触发（含命中缓存与强制重算），插件图标角标与网页右键菜单在 50ms 内实时同步更新 | 2026-12-10 已修复并验证（Rust 7/7、Swift 9/9、Chrome 同步单测通过，已重打 Release `.dmg`） |
| **T2.8** | `[x]` | Extension | 优化 Chrome 多题页面 DOM 精准提取（方案 1「点哪道解哪道」：防止向上爬到多题列表大容器、支持判断题/简答题/无字母选项、点空白处按坐标就近匹配、右键重算锁定右击题目、支持整题划选优先且不被三击误选劫持） | 一页多题场景下，点哪道题（含选择/判断/简答/题旁空白/右键重算）均精准只提取该道题 | 2026-12-10 已完成并通过 7 场景多题 DOM 自动化测试 |
| **T2.9** | `[x]` | Swift / AppKit | 隐藏 macOS Dock 图标（`LSUIElement` + `.accessory`），升级顶部菜单栏专属状态图标与完整管理下拉菜单，主窗口独立托管（关闭隐藏至菜单栏、点击菜单栏随时唤起、支持标准 `⌘C/V/W/Q` 快捷键） | App 启动后不显示 Dock 图标，顶部菜单栏显示清晰图标与实时状态，可完整管理配置/历史/暂停/识别/退出 | 2026-12-10 已完成（`MenuBarIconRenderer.swift` + `AppDelegate.swift` + `LSUIElement`，已重打并校验 Release `.dmg`） |
| **T2.10** | `[x]` | Rust + Swift | 支持配置多个 AI 模型与优先级降级回退（A 失败自动切换 B / C，独立 Keychain API Key、独立启用开关、排序与单模型连通性测试，兼容旧单模型配置无感迁移） | 主力模型报错/超时时自动降级调用下一个启用模型并记录实际命中的模型名称，Rust Mock HTTP 多模型降级单测通过 | 2026-12-10 已完成（`models.rs` + `engine.rs` + `KeychainStore.swift` + `AiModelsTabView`，Rust 8/8、Swift 10/10 全通） |
| **T2.11** | `[x]` | Swift / SwiftUI | 拆分「配置与权限」为独立 Tab 页（解析与历史 / AI 模型 / Chrome 插件 / 触发与展示 / 系统权限），并在顶部菜单栏新增「圆形扇区」显示模式（单个圆按选项顺时针均分 4 区，选哪个区绿亮哪个区，如 `AD` 亮 1/4 区；判断正确=全绿满圆、错误=绿半圆；待机空心圆环） | Tab 切换清爽无拥挤感，菜单栏支持「趣味手势 / 圆形扇区 / 极简数字」三风格实时切换与预览 | 2026-12-10 已完成（`MenuBarIconRenderer.swift` + `SettingsView.swift` + `AppDelegate.swift`，已重打 Release `.dmg` 并安装） |
| **T2.12** | `[x]` | Swift / AppKit | MacBook 刘海屏专属周围动效（`NotchOverlayController`）：精准探测物理刘海坐标，透明穿透窗口不抢焦点；识别中沿刘海 U 型边缘平滑流光动画；出结果时刘海底部均分 4 段微光灯（选哪个亮哪段；判断均分 2 段：正确=亮左边、错误=亮右边）；简答题在刘海下方灵动岛式微展核心词；支持开关与自动淡出时长自由调节 | 在 M 系列刘海屏上严丝合缝贴合刘海边缘，无鼠标阻挡，全屏/多桌面可见，支持预览与开关/淡出时长设置 | 2026-12-10 已完成（`NotchOverlayController.swift` + CoreAnimation GPU 渲染，16:18 按习惯调整判断题为正确亮左/错误亮右） |
| **T2.13** | `[x]` | Full Stack | 多类型触发规则与「免按键鼠标轨迹手势」：支持同时启用/自由组合「同位置连点」与「无按键移动手势（画圆 ○ / 画五角星 ☆ / 画三角形 △ / 画 Z 字）」，macOS 全局与 Chrome 插件双端同步（Chrome 端按手势中心自动锁定「圈哪道解哪道」），并在设置页内置「免按键试画练习板」 | 左右键都不按下时画圆/五角星/三角形/Z字稳定触发且日常移动零误触，Swift/Rust/Chrome 单元测试全通 | 2026-12-10 已完成（`MouseGestureDetector.swift` + `MouseTriggerMonitor.swift` + `GesturePracticePadView` + `extension/content.js`，Rust 8/8、Swift 13/13、Chrome 5/5 全通） |

---

## 四、进度与上下文回填日志（Progress Log）

* **2026-12-10 16:45**
  * **精简菜单栏下拉菜单 + 支持自定义菜单栏图标（JPG / PNG）**：
    * [AppDelegate.swift](./app/Sources/QuestionToolsApp/AppDelegate.swift)：按用户要求点击顶部菜单栏图标后仅保留「设置…」（`⌘,`）一项，打开主窗口；其余功能（历史、暂停、风格切换、导出插件等）均在主窗口内操作，退出可在主窗口激活时 `⌘Q`。
    * [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift)：新增 `chooseCustomMenuBarIcon` / `importCustomMenuBarIcon` / `resetCustomMenuBarIcon`，图片复制到 `~/Library/Application Support/QuestionTools/` 并持久化路径（`qt.customMenuBarIconPath`），按 18pt 高等比缩放；待机显示自定义图片、暂停时显示置灰图片，识别中与出结果仍按所选显示风格展示。
    * [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift)：「触发与展示」页新增自定义图标预览、选择图片与恢复默认按钮。

* **2026-12-10 16:18**
  * **优化刘海屏判断题亮灯规则**：按用户习惯调整 [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift) 的 `syncNotchOverlay`，判断题均分 2 段显示——**正确（`"1"`）亮左边（`litSectors: [1]`）**、**错误（`"2"`）亮右边（`litSectors: [2]`）**（原为正确全亮、错误亮左边），同步更新 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift)、[NotchOverlayController.swift](./app/Sources/QuestionToolsApp/NotchOverlayController.swift) 与 `AGENTS.md`，并重新打包安装验证。

* **2026-12-10 16:14**
  * **完成 `T2.13`（多类型触发规则与免按键鼠标轨迹手势）**：
    * Rust [models.rs](./core/question-tools-core/src/models.rs) 与 [local_bridge.rs](./core/question-tools-core/src/local_bridge.rs) 扩展 `click_trigger_enabled`、`gesture_trigger_enabled`、`gesture_types`、`gesture_min_size_px`、`gesture_max_duration_ms`，通过 `/v1/status` 与 `/v1/events/wait` 自动实时同步给 Chrome 插件。
    * Swift 新增 [MouseGestureDetector.swift](./app/Sources/QuestionToolsKit/MouseGestureDetector.swift)（滚动轨迹窗口 + RDP 折线简化 + 曲率闭合与自交校验）：不按任何鼠标按键即可稳定识别**画圆 ○**（顺/逆时针）、**画五角星 ☆**（一笔画、5 边自交与 144° 锐角校验，不与三角形冲突）、**画三角形 △**、**画 Z 字**，自动忽略绘制前正常接近移动且日常移动零误触；[MouseTriggerMonitor.swift](./app/Sources/QuestionToolsApp/MouseTriggerMonitor.swift) 仅在 `NSEvent.pressedMouseButtons == 0` 时采样 `.mouseMoved`。
    * 设置页 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift) 新增多触发独立开关、手势多选、尺寸/时长调节与内置 **「免按键手势试画练习板」**（实时绘制轨迹与识别成功反馈）。
    * Chrome [content.js](./extension/content.js) 与 [background.js](./extension/background.js) 镜像同套免按键手势算法，触发时自动按**手势中心坐标**锁定多题页中的目标题目（真正实现「圈哪道解哪道」）。
    * 全量验证：Rust 8/8、Swift 13/13、Chrome 5 场景手势单测全通，已固定证书重打 Release `.dmg` 并覆盖安装启动。
* **2026-12-10 15:44**
  * **新增自定义高亮主题色选择（联动圆形扇区 + MacBook 刘海屏微光）**：
    * 在 [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift)、[MenuBarIconRenderer.swift](./app/Sources/QuestionToolsApp/MenuBarIconRenderer.swift)、[NotchOverlayController.swift](./app/Sources/QuestionToolsApp/NotchOverlayController.swift) 与 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift) 新增 6 组快捷主题色（翠绿/冰蓝/灵动紫/琥珀橙/玫红/极简白）+ macOS 原生 `ColorPicker` 自由取色并持久化；切换颜色后顶部菜单栏圆形扇区与刘海屏 U 型流光/分段微光灯/简答灵动岛细光条均毫秒级实时同步变色。
* **2026-12-10 15:37**
  * **完成 `T2.12`（MacBook 刘海屏 U 型流光 + 4 分段微光绿灯 + 简答灵动岛微展）**：
    * 新增 [NotchOverlayController.swift](./app/Sources/QuestionToolsApp/NotchOverlayController.swift)：通过 `NSScreen.safeAreaInsets.top` 与 `auxiliaryTopLeftArea`/`auxiliaryTopRightArea` 精确计算 MacBook 物理刘海坐标（自动监听外接屏/分辨率变化，无刘海屏自动顶部居中兼容）；透明、不抢焦点、点击穿透（`ignoresMouseEvents = true`）、全屏与多桌面常驻（`fullScreenAuxiliary`）。
    * 基于 CoreAnimation 纯 GPU 渲染：识别中沿刘海左-底-右 U 型外缘呈现平滑往返流光跑马灯；客观题在刘海正下方均分 4 段（含 E/F 自动 5/6 段）翠绿微光灯（选哪个区就亮哪段）；判断题正确=整条全绿、错误=半段绿亮；简答题在刘海下方无缝微展纯黑圆角灵动岛显示核心词。
    * 接入 [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift)、[AppDelegate.swift](./app/Sources/QuestionToolsApp/AppDelegate.swift) 与 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift)：提供开关、自动淡出时长（常驻 / 3s / 5s / 8s / 15s / 30s）与实时联动预览。
* **2026-12-10 15:24**
  * **完成 `T2.10`（多 AI 模型配置与失败自动降级链）**：
    * Rust [models.rs](./core/question-tools-core/src/models.rs)、[config_store.rs](./core/question-tools-core/src/config_store.rs)、[ai_client.rs](./core/question-tools-core/src/ai_client.rs) 与 [engine.rs](./core/question-tools-core/src/engine.rs) 新增 `AiModelProfile` 列表与 `set_runtime_api_keys` 批量内存 Key 映射；支持按优先级顺序自动调用与失败降级（A 失败自动切换 B / C，历史记录标注 `模型名 (降级自 ...)`），兼容旧单模型 `config.json` 自动迁移及本地 Ollama 免 Key 调用；新增 Mock HTTP 多模型降级单元测试通过（Rust 8/8）。
    * Swift [KeychainStore.swift](./app/Sources/QuestionToolsApp/KeychainStore.swift) 支持按模型 ID 独立存储/删除 Keychain API Key 并无感兼容旧版默认 Key。
  * **完成 `T2.11`（设置页拆分为独立 Tab + 菜单栏「圆形扇区」模式）**：
    * 主窗口拆分 5 个独立 Tab 页：`解析与历史` / `AI 模型` / `Chrome 插件` / `触发与展示` / `系统权限`（[QuestionToolsApp.swift](./app/Sources/QuestionToolsApp/QuestionToolsApp.swift)、[SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift)、[AppDelegate.swift](./app/Sources/QuestionToolsApp/AppDelegate.swift)）。
    * [MenuBarIconRenderer.swift](./app/Sources/QuestionToolsApp/MenuBarIconRenderer.swift) 与 [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift) 新增「圆形扇区」模式：单个圆按选项顺时针均分 4 扇区（1=右上、2=右下、3=左下、4=左上；含 E/F 自动 5/6 等分），**选哪个区域就点亮哪个区域为翠绿色**（如多选 `AD` 同时绿亮 1、4 两区），待机空心圆环 `○`，判断 `正确=全绿满圆、错误=绿半圆`；顶部菜单栏下拉与设置页均支持三风格实时切换与预览。
* **2026-12-10 15:03**
  * **新增顶部菜单栏「趣味单色矢量手势」模式 + 「数字 / 手势」一键切换**：
    * 升级 [MenuBarIconRenderer.swift](./app/Sources/QuestionToolsApp/MenuBarIconRenderer.swift)：矢量手绘 16×18pt 单色模板手势（`isTemplate = true` 自动适配浅/深色菜单栏）——待机握拳 `✊`（0 指）、1~5 根清晰可数手指（`A/B/C/D/E → 1/2/3/4/5` 指、判断 `对/错 → 1/2` 指）、多选并排显示多个手势并带极淡分隔点防粘连，识别中保留 12 帧平滑转圈动画。
    * 在 [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift)、[AppDelegate.swift](./app/Sources/QuestionToolsApp/AppDelegate.swift) 与 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift) 增加「趣味手势 / 极简数字」一键切换与持久化，设置页支持全部手势实时预览。
    * 已通过 `swift test`（10/10）、固定证书打包最新 Release `.dmg` 并覆盖安装运行。
* **2026-12-10 14:54**
  * **升级顶部菜单栏为「极简隐蔽纯数字显示模式」**：
    * 新增 [MenuBarAnswerFormatter.swift](./app/Sources/QuestionToolsKit/MenuBarAnswerFormatter.swift) 及单元测试：单选 `A/B/C/D → 1/2/3/4`，多选组合 `ABD → 124`，判断 `对/错 → 1/2`，简答题直接显示极简核心词。
    * 精简 [MenuBarIconRenderer.swift](./app/Sources/QuestionToolsApp/MenuBarIconRenderer.swift) 与 [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift)：移除全部常驻图标与彩色方块；待机显示 `0`、暂停显示 `-`、识别中显示 12 帧平滑单色矢量转圈动画、出结果仅显示纯数字/核心词（点击即可展开完整答案、解析与管理菜单）；同步更新设置页预览按钮。
    * 已通过 `swift test`（10/10）、固定证书重打 Release `.dmg` 并直接覆盖安装运行。
* **2026-12-10 14:40**
  * **优化打包签名机制（避免每次重装重授系统权限）**：
    * 升级 [build-app.sh](./scripts/build-app.sh)：支持环境变量 `CODESIGN_IDENTITY` 指定签名身份，未指定时自动按 `Developer ID Application` → `Apple Development` → 匿名签名（`-`）顺序回退；使 macOS TCC 按「Bundle ID + 固定证书身份」持久记住辅助功能、屏幕录制与 Keychain 权限。
    * 已用本机 `Apple Development` 证书重新打包 Release `.dmg` 并覆盖安装至 `/Applications/QuestionTools.app`。
* **2026-12-10 14:31**
  * **完成 `T2.8`（Chrome 多题页面「点哪道解哪道」精准单题提取）**：
    * 重构 [content.js](./extension/content.js)：改用直接遍历在线 DOM 保留块级换行；新增 `isMultiQuestionContainer`（识别多组 `radio`/`checkbox`、多道独立子题、重复 `A.`/`B.` 选项组、多明确题型头及多简答 `textarea`，同时排除「题干+选项拆成兄弟节点」与「含 `1. 2. 3.` 组合项的单题」误判）；点击某题时严格停在单题边界不再向上爬升进多题列表；点击题目旁空白处按鼠标坐标就近匹配单题；三击触发时防止浏览器原生选中单行劫持完整题目；记录右击目标与坐标，右键菜单点击「重新识别此题（跳过缓存）」直接锁定右击那道题（联动更新 [background.js](./extension/background.js)）。
    * 验证：7 场景多题 DOM 自动化测试全通（第 2 题选项点击、无字母判断题、简答题、题旁空白坐标匹配、组合项单题、三击单行误选防护、右击重算锁定）。
  * **完成 `T2.9`（隐藏 macOS Dock 图标，升级纯顶部菜单栏图标与管理体验）**：
    * [build-app.sh](./scripts/build-app.sh) `Info.plist` 新增 `LSUIElement = true`，[AppDelegate.swift](./app/Sources/QuestionToolsApp/AppDelegate.swift) 切换 `.accessory` 策略并独立托管主窗口（点击关闭按钮或 `⌘W` 仅隐藏至顶部菜单栏不退出，内置标准编辑菜单保障 `⌘C/V/X/A/Z/W/Q` 快捷键原生可用）。
    * 新增 [MenuBarIconRenderer.swift](./app/Sources/QuestionToolsApp/MenuBarIconRenderer.swift) 并移除 `DockIconRenderer.swift`：待机极简 `Q` 单色模板图标（自适应浅/深色菜单栏），已暂停虚线图标，识别中橙色、选择/判断绿色、简答题紫色、异常红色圆角徽标 + 简洁文字；顶部菜单栏下拉提供完整状态、最新答案/题目/解析预览、恢复极简图标、显示/隐藏主窗口、立即识别、暂停监听、导出 Chrome 插件与退出入口。
    * 同步更新 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift)、[HistoryReviewView.swift](./app/Sources/QuestionToolsApp/HistoryReviewView.swift)、[build-dmg.sh](./scripts/build-dmg.sh)、[AGENTS.md](./AGENTS.md) 与 [README.md](./README.md)。
    * 全量验证：`cargo test` 7/7 通过、`swift test` 9/9 通过、Release 打包产出 `build/QuestionTools-0.1.0-arm64.dmg`（3.7 MB），`LSUIElement=true` 与 `codesign --verify --deep --strict` 校验通过。
* **2026-12-10 11:43**
  * **修复 `T2.7`（Chrome 浏览器插件右键菜单与图标角标非实时同步 Bug）**：
    * 根因定位：1）MV3 `chrome.alarms` 最小轮询间隔被 Chrome 限制在 30–60s，macOS 端识别或缓存命中后插件需等下次闹钟才拉取；2）`syncStatusAndHeartbeat` 同步到新结果时只刷新了右键菜单，漏调 `setActionBadge` 更新图标角标；3）同题命中缓存复用相同 `record.id`，仅比对 `id` 会漏刷新；4）识别中未清空旧右键菜单，易看到上一题旧答案。
    * 修复方案：
      * Rust [local_bridge.rs](./core/question-tools-core/src/local_bridge.rs) 与 [engine.rs](./core/question-tools-core/src/engine.rs) 引入单调递增版本号 `revision` + `Condvar` 实时通知，新增 `GET /v1/events/wait?since=<rev>&timeout_ms=22000` 长轮询推送接口与 `notify_solving_started` / `notify_solving_error`；无论 Chrome 还是 macOS 端触发（含缓存命中）均毫秒级唤醒推送。
      * Swift [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift) 在 macOS 端开始识别和发生异常时同步广播事件。
      * Chrome 插件 [background.js](./extension/background.js) 维护持久化长轮询循环，统一经由 `applyRealtimeState` 同时更新图标角标（`…` / `A` / `ABD` / `✓` / `简` / `!` + 白色前景）与网页右键菜单（识别中即时显示「正在识别当前题目…」，出结果立刻切换最新答案与题目）；[content.js](./extension/content.js) 在右击前顺手唤醒后台防休眠。
    * 验证：Chrome 实时状态同步单测、`cargo test`（含 `/v1/events/wait` 毫秒级唤醒测试）、`swift test` 全部通过，并重新打包产出最新 Release `.dmg`。
* **2026-12-10 11:33**
  * **排查并修复 Release `.app` 打开后窗口无法点击/看似卡住的问题**：
    * 通过 `sample` 与系统日志（`/usr/bin/log`）定位到 4 处根因：
      1. `AppDelegate.openMainWindow` 遍历 `NSApp.windows` 时误对 `NSStatusBarWindow` 调用 `makeKeyAndOrderFront`，触发 `Warning: -[NSWindow makeKeyWindow] called on <NSStatusBarWindow>` 导致主窗口失焦，且点击 Dock 会强制切回历史页；现改为仅过滤 `level == .normal && canBecomeKey` 的主窗口并在启动时主动激活。
      2. `@main QuestionToolsApp` 根节点挂载了 `@ObservedObject` + `.windowResizability(.contentMinSize)`，叠加 `PermissionsManager`（每 2s）与 `AppState`（每 5s）无条件写入 `@Published`，导致 SwiftUI 持续重算窗口约束与吞点击；现改为移除 `App` 根观察与 `.contentMinSize`，仅在状态真正变化时更新 `@Published`，并在两项权限都授完后自动停止轮询。
      3. `KeychainStore.loadApiKey` / `saveApiKey` 原在启动阶段和每次改配置时同步运行在主线程，重签名后易触发系统 Keychain 授权阻塞（日志出现 `AppleEvent activation suspension timed out`）；现改为全部延后到 `applicationDidFinishLaunching` 之后异步后台读写，且仅在 API Key 实际变更时写 Keychain。
      4. 移除 `MouseTriggerMonitor` 不必要的 `localMonitor`，避免监听或接触本应用窗口内部任何鼠标事件。
    * 已重新构建 Release `.dmg`（`build/QuestionTools-0.1.0-arm64.dmg`）并运行单元测试验证。
* **2026-12-10 11:12**
  * **完成 `T2.6`（macOS Apple Silicon Release `.dmg` 安装包 + 内置 Chrome 拓展）**：
    * [AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift) 与 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift) 新增「导出并打开 Chrome 插件目录」按钮，可将 `.app/Contents/Resources/chrome-extension/` 一键同步导出至 `~/Library/Application Support/QuestionTools/chrome-extension/` 并在 Finder 定位（同时复制路径），解决 Chrome 文件选择器无法直接进入 `.app` 内部的问题。
    * [build-app.sh](./scripts/build-app.sh) 升级支持自动生成多分辨率原生 `AppIcon.icns` 并将 `extension/` 完整内置进 `QuestionTools.app/Contents/Resources/chrome-extension/`。
    * 新增 [build-dmg.sh](./scripts/build-dmg.sh)，执行 Release 编译并产出压缩镜像 `build/QuestionTools-0.1.0-arm64.dmg`（3.7 MB），内含 `QuestionTools.app`、`Applications` 快捷方式、`Chrome插件/` 副本及 `安装说明.txt`。
    * 验包结果：实机挂载 `.dmg` 校验目录结构完整、`codesign --verify --deep --strict` 通过、`swift test` 9/9 通过。
* **2026-12-10 11:03**
  * **按用户要求取消并彻底移除鼠标悬浮图标提示（`T1.9b`）**：
    * 删除 `app/Sources/QuestionToolsApp/DockHoverPreviewController.swift`；清理 `AppState.swift`、`SettingsView.swift`、`HistoryReviewView.swift`、`LocalBridgeAdapter.swift`、`scripts/build-app.sh`、`extension/README.md` 及 Rust `AppConfig.dock_hover_preview_enabled`（旧 `config.json` 反序列化自动忽略未知字段，保持向前兼容）。
    * 重新构建签名 `build/QuestionTools.app`，同步更新 `AGENTS.md` 与 `DEVELOPMENT_PLAN.md`。
* **2026-12-10 10:56**
  * **完成 `T2.5`（Chrome 网页右键菜单实时展示已识别题目与答案）**：
    * [manifest.json](./extension/manifest.json) 新增 `contextMenus` 权限。
    * [background.js](./extension/background.js) 实现串行化 `syncContextMenu`：仅在插件启用且题目识别完成后生成唯一顶级右键菜单项（直接在网页一级右键菜单显示 `答案 ｜ 题干预览`，悬停展开子菜单分行展示完整题目+选项、参考答案、解析摘要，以及「复制题目、答案与解析」「重新识别当前页」「隐藏本次右键显示」）；同时处理了 Chrome `%s` 百分号转义（`%` → `%%`）及与 macOS 客户端最新结果的自动同步。
    * [content.js](./extension/content.js) 新增 `COPY_TEXT_TO_CLIPBOARD` 剪贴板写入支持（兼容 `navigator.clipboard` 与 `execCommand` 兜底）。
    * 验证：`manifest.json` 校验、`node --check` 全部 JS 语法检查、以及模拟 `chrome.contextMenus` 单元测试全部通过。
* **2026-12-10 10:39**
  * **Phase 1 真机验收完成（`T1.13`）& Phase 2 Chrome 浏览器插件协同（`T2.1`–`T2.4`）全部开发完成并验证通过**：
    * **Rust 本地桥接服务（`T2.1`）**：新增 [local_bridge.rs](./core/question-tools-core/src/local_bridge.rs)（基于 `tiny_http` 仅监听 `127.0.0.1:17653`，带自动生成/可重置的本地鉴权 Token 与 CORS 支持），提供 `/health`、`/v1/status`、`/v1/chrome/heartbeat`、`/v1/solve-dom`、`/v1/solve-screenshot` 接口；通过 UniFFI `BridgeDelegate` 回调实时驱动 macOS Dock / 菜单栏 / 悬浮校验窗 / 历史库，并在截图回退时同步调用 Swift Apple `Vision` OCR。
    * **macOS 双端协同与设置页（`T2.4`）**：新增 [LocalBridgeAdapter.swift](./app/Sources/QuestionToolsApp/LocalBridgeAdapter.swift)，扩展 [VisionOCRService.swift](./app/Sources/QuestionToolsApp/VisionOCRService.swift)、[AppState.swift](./app/Sources/QuestionToolsApp/AppState.swift) 与 [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift)；当 Chrome 在前台且插件在线时，macOS 端给予 350ms 优先让位窗口（防止重复请求 AI），若为 `file://` PDF 等插件受限页则自动兜底走系统截屏 OCR。
    * **Chrome Manifest V3 插件（`T2.2` / `T2.3`）**：创建零构建依赖的 [extension/](./extension/)（`manifest.json`、`background.js`、`content.js`、`popup.html/css/js`、`icons/`、`README.md`），自动同步 macOS 连点触发配置，智能识别普通网页 DOM 题干与选项，遇到 PDF / Canvas / 图片 / 稀疏 DOM 自动回退 `captureVisibleTab` 交由本地 Apple Vision OCR。
    * **全量自动化验证**：`extension/manifest.json` 校验通过、`node --check` 全部 JS 语法通过、`cargo test` **7/7 通过**、`swift test` **9/9 通过**、`./scripts/build-app.sh debug` 已打包最新 `build/QuestionTools.app`。
* **2026-12-10 10:20**
  * **Phase 1 — M3 & M4（`T1.5`–`T1.12`）全部完成并完成全量构建测试**：
    * **Rust 核心层（`T1.5`–`T1.8`）**：
      * [config_store.rs](./core/question-tools-core/src/config_store.rs)：原子读写 `config.json` 持久化配置（不含 API Key）。
      * [ocr_clean.rs](./core/question-tools-core/src/ocr_clean.rs)：OCR 清洗 + 忽略标点与空白抖动的 SHA-256 归一化去重哈希。
      * [ai_client.rs](./core/question-tools-core/src/ai_client.rs)：OpenAI 兼容客户端（`reqwest` + `rustls-tls`），兼容 DeepSeek/OpenAI/Ollama URL、`<think>` 思考标签、Markdown JSON 围栏与各题型标签规范化（`A`/`ABD`/`✓`/`✗`/`简`），并支持连通性延迟测试。
      * [storage.rs](./core/question-tools-core/src/storage.rs)：内嵌 SQLite（`rusqlite` bundled）本地缓存查询、历史分页/关键词搜索、收藏错题、单删与保留收藏清空。
      * [engine.rs](./core/question-tools-core/src/engine.rs)：线程安全 `QuestionEngine` UniFFI 对象，网络请求期间不持数据库锁。
    * **macOS 原生界面与静默展示层（`T1.9`–`T1.12`）**：
      * [KeychainStore.swift](./app/Sources/QuestionToolsApp/KeychainStore.swift)：API Key 存入 macOS Keychain。
      * [DockHoverPreviewController.swift](./app/Sources/QuestionToolsApp/DockHoverPreviewController.swift)：`T1.9b` 通过辅助功能定位 Dock 中本应用图标坐标 + 不抢焦点 `.nonactivatingPanel` 展示完整 OCR 原文校验窗（同时支持顶部菜单栏原生悬浮与滚动查看）。
      * [AppDelegate.swift](./app/Sources/QuestionToolsApp/AppDelegate.swift)：顶部菜单栏同步展示与动态下拉菜单（最新结论、摘要解析、强制重算、暂停/恢复、打开设置）。
      * [SettingsView.swift](./app/Sources/QuestionToolsApp/SettingsView.swift) 与 [HistoryReviewView.swift](./app/Sources/QuestionToolsApp/HistoryReviewView.swift)：完整设置页（含 DeepSeek/OpenAI/Ollama 预设与连通性测试）及双栏历史复盘页（搜索、收藏、复制解析、原始 OCR 对照）。
    * **自动化验证**：`cargo test` **6/6 通过**（含本地 Mock HTTP 端到端与缓存命中验证），`swift test` **8/8 通过**，`./scripts/build-app.sh debug` 已打包签名完整 MVP 版 `build/QuestionTools.app`。
  * **下一步**：请用户执行 `open build/QuestionTools.app` 进行 `T1.13` 真机端到端实测（授予权限 + 填写 DeepSeek API Key + 实测连点识别、Dock 悬浮 OCR 校验与解析复盘）；验收通过或微调后启动 **Phase 2（Chrome 插件协同）**。
* **2026-12-10 10:13**
  * **Phase 1 — M1 & M2（`T1.1`–`T1.4`）全部完成并验证通过**：
    * 新增可测试模块 `QuestionToolsKit`（[TriggerConfig.swift](./app/Sources/QuestionToolsKit/TriggerConfig.swift)、[OCRLayoutFormatter.swift](./app/Sources/QuestionToolsKit/OCRLayoutFormatter.swift)），将连点判定状态机与 OCR 阅读顺序排版抽离为纯逻辑并通过单元测试。
    * 完成 `T1.1` [PermissionsManager.swift](./app/Sources/QuestionToolsApp/PermissionsManager.swift)：实时检测辅助功能与屏幕录制权限、每 2 秒自动刷新、一键发起系统授权并跳转对应设置页。
    * 完成 `T1.2` [MouseTriggerMonitor.swift](./app/Sources/QuestionToolsApp/MouseTriggerMonitor.swift)：默认「鼠标左键同位置连点 3 次」，支持自定义按键、次数、容差半径、时间窗口与冷却防抖，且默认忽略本应用内点击防止误触。
    * 完成 `T1.3` [ScreenCaptureService.swift](./app/Sources/QuestionToolsApp/ScreenCaptureService.swift) 与 [RegionSelectorWindow.swift](./app/Sources/QuestionToolsApp/RegionSelectorWindow.swift)：基于 `SCScreenshotManager` 实现活跃窗口（按点击坐标精确定位窗口）/ 全屏 / 拖拽框选固定区域三模式无闪烁截屏。
    * 完成 `T1.4` [VisionOCRService.swift](./app/Sources/QuestionToolsApp/VisionOCRService.swift)：基于 Apple `VNRecognizeTextRequest`（中简/中繁/英文精确模式 + 自动语言检测）实现离线 OCR，并结合 `OCRLayoutFormatter` 与 Rust `normalize_ocr_text` 规整输出。
    * 验证：`cd app && swift test` **7/7 全部通过**，`./scripts/build-app.sh debug` 成功重新打包签名 `build/QuestionTools.app`。
  * **下一步**：进入 **Phase 1 — M3（`T1.5`–`T1.8`）**：Rust 核心配置持久化 + Swift Keychain、题目去重缓存、OpenAI 兼容（DeepSeek）客户端与结构化解析、SQLite 历史库。
* **2026-12-10 10:08**
  * **Phase 0（`T0.2`–`T0.4`）全部完成并验证通过**：
    * 初始化 Git 仓库、`.gitignore` 与 `core/`、`app/`、`scripts/` 目录。
    * 搭建 `core/` Rust Workspace（`question-tools-core` + 内建 `uniffi-bindgen` 0.28），实现 `core_health_check`、`normalize_ocr_text` 与核心 FFI 类型，`cargo test` 2/2 通过。
    * 搭建 `app/` SwiftPM 原生 SwiftUI 应用（含 `QuestionToolsCoreFFI`、`QuestionToolsCore`、`QuestionToolsApp` 及 `QuestionToolsCoreTests`），实现初版 `DockIconRenderer` 动态大字重绘与顶部菜单栏同步。
    * 创建 [scripts/build-rust.sh](./scripts/build-rust.sh) 与 [scripts/build-app.sh](./scripts/build-app.sh)，成功打包签名产出 `build/QuestionTools.app`，且 `cd app && swift test` 跨 FFI 集成测试 2/2 通过。
    * 已将构建与测试命令补充至 [AGENTS.md](./AGENTS.md)。
  * **下一步**：进入 **Phase 1 — M1/M2（`T1.1`–`T1.4`）**：系统权限检测引导、左键同位置连点 3 次全局触发器、`ScreenCaptureKit` 窗口/屏幕采集、Apple `Vision` 离线 OCR。
* **2026-12-10 10:04**
  * 用户确认全部 MVP 交互细节：默认**左键同位置连点 3 次**；选择题大号显示 `A`/`ABD`/`✓`/`✗`，简答题 Dock 显示 `简`（或 2–3 字核心词）、菜单栏显示简短要点；新增**鼠标悬浮 Dock 图标显示完整 OCR 题目文本用于校验识别准确性**（任务 `T1.9b`）。
* **2026-12-10 10:01**
  * 完成本地环境检查：macOS 15.7.3 (`arm64`)、Rust `1.94.0`、Swift `6.2.3`、Xcode `26.2`、`git` 均已就绪；未安装 `xcodegen` 与全局 `uniffi-bindgen`（将采用 SwiftPM + workspace 内建 `uniffi-bindgen` 方案，零额外全局依赖）。
  * 完成 `T0.1`：更新 [AGENTS.md](./AGENTS.md) 并创建本计划表 [DEVELOPMENT_PLAN.md](./DEVELOPMENT_PLAN.md)。
  * 下一步：向用户同步 3 个关键体验/技术细节后，立即启动 Phase 0 脚手架搭建（`T0.2` – `T0.4`）。

---

## 五、技术备忘与风险跟踪

1. **Dock 图标悬浮预览实现边界（`T1.9b`）**：macOS 系统进程 `Dock` 独立渲染 `NSDockTile`，不直接向宿主进程发送 `mouseEntered` 事件。我们将复用已授权的辅助功能（Accessibility）权限读取 `com.apple.dock` 中本应用 `AXApplicationDockItem` 的实时屏幕位置，在鼠标悬浮停顿后弹出不抢焦点的浮动 `NSPanel` 展示完整 OCR 原文，移开自动隐藏；若未授辅助功能或 Dock 被隐藏，顶部菜单栏图标的原生悬浮预览无缝兜底。
2. **左键连点 3 次的副作用**：在普通文本区域连点左键 3 次会触发系统的「选中整段」，属于系统默认行为；设置页将保留触发按键（左/右/中键）、连点次数、时间窗口与容差半径可配，便于随时按需调整。
3. **TCC 权限与本地开发签名**：macOS 录屏权限与辅助功能权限绑定 `.app` 的 Bundle ID 与签名标识。打包脚本已固定 Bundle ID（`com.questiontools.app`），便于开发阶段稳定测试权限。
