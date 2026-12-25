# Popback

## 项目定位

Popback 是面向 macOS 14+ 的本地优先剪贴板历史、彩色钉板、锚定快速预览与顺序剪贴队列应用，基于 `Swift 6`、`SwiftUI`、`AppKit` 与 `SwiftData` 构建。`CLAUDE.md` 软链指向本文件。

## 仓库结构

```text
.
├── Popback/
│   ├── Models/               # SwiftData 模型（ClipboardItem、Pinboard、PinboardEntry、ExcludedApp）与文件载体
│   ├── Panel/                # 非激活式 NSPanel、面板控制器、Quick Look 面板与 Clip Queue 悬浮窗
│   ├── Services/             # 剪贴板监听、类型分类、直接粘贴、剪贴队列、存储备份与 Debug 截图/视频无头渲染
│   ├── Views/                # 历史与钉板卡片流、防抖搜索导航栏、CardContent、Preview 预览器、Onboarding 与 Settings
│   ├── Utilities/            # DesignTokens、内容指纹、滚动复位追踪、气泡定位、快捷键与权限辅助
│   ├── Resources/            # Assets.xcassets 与 11 语种 Localizable.xcstrings
│   ├── AppState.swift        # 主线程状态协调（面板显隐、标签切换、过滤结果、撤销栈与队列联动）
│   ├── SearchState.swift     # 搜索防抖、筛选快照与后台 ModelContext 分页查询
│   └── PopbackApp.swift      # 应用入口、菜单栏场景、SwiftData 容器容灾恢复与无头渲染入口
├── Tests/                    # 独立单元测试套件（XCTest + Swift Testing）
├── scripts/                  # 日常版安装、DMG 打包、静态截图生成与演示视频录制脚本
├── design/                   # 应用图标 SVG 源文件
├── docs/                     # 发布验收流程与 README 图像资源
└── project.yml               # XcodeGen 工程配置单一事实来源
```

## 核心数据流

```mermaid
flowchart LR
    PB["NSPasteboard 轮询"] -->|"忽略 OwnPasteboardWrite 与排除应用"| CLS["40ms 稳态采样 + 类型识别"]
    CLS -->|"ClipFingerprint 仅相邻去重"| ROUTE{"ClipQueue 是否开启"}
    ROUTE -->|"否"| STORE[("SwiftData 本地库 + 增量备份")]
    ROUTE -->|"是"| QUEUE["入队 ClipQueue 悬浮窗"]
    STORE -->|"后台 #Predicate 下推 + 分页"| PANEL["非激活 NSPanel 历史 / 钉板"]
    PANEL -->|"选中直贴 / Space Quick Look"| WRITE["OwnPasteboardWrite 写回 + DirectPaste"]
    QUEUE -->|"监听 ⌘V 依次出队"| WRITE
```

## 环境与常用命令

- **环境要求**：macOS 14+、Xcode 26+（Swift 6.2 工具链）、`xcodegen`
- **工程生成**：`Popback.xcodeproj` 由 `project.yml` 生成（已列入 `.gitignore`），增删源码文件或修改构建配置后必须先执行 `xcodegen generate`。

```sh
xcodegen generate                                                                # 重新生成 Xcode 工程
xcodebuild -project Popback.xcodeproj -scheme Popback -destination 'platform=macOS' test  # 运行全量单元测试
./scripts/install-local.sh                                                       # 构建并原子更新 /Applications/PopbackLocal.app
./scripts/package-dmg.sh --local                                                 # 构建本地 Release 通用架构验收 DMG（输出至 dist/）
./scripts/render-screenshots.sh                                                  # 基于 DebugDemoSeeder 刷新 README 与引导页 @2x 截图
./scripts/record-readme-demo.sh                                                  # 离屏生成演示视频与循环 GIF（支持 --locale=zh-CN --no-captions）
```

## 构建配置与存储隔离

三套配置各自拥有独立的 `UserDefaults` 域与 `~/Library/Application Support/<Bundle ID>/` 数据库；切换运行版本前应先退出另一版本，避免争抢全局快捷键。

| 配置 | 产物 | Bundle ID | URL Scheme | 用途 |
| --- | --- | --- | --- | --- |
| `Debug` | `PopbackDev.app` | `io.github.share-man-man.popback.dev` | `popback-dev://` | 开发调试、演示数据注入（`--seed-demo`）及无头截图/视频渲染 |
| `Local` | `/Applications/PopbackLocal.app` | `io.github.share-man-man.popback.local` | `popback-local://` | 日常本机自用安装 |
| `Release` | `Popback.app` | `io.github.share-man-man.popback` | `popback://` | 双架构签名、公证与 DMG 分发 |

## 架构与实现约束

- **系统兼容与严格并发**：保持 `macOS 14.0` 部署目标与 `SWIFT_STRICT_CONCURRENCY: complete`。操作 AppKit 窗口、面板及 UI 状态的代码标注 `@MainActor`；全文检索与多条件过滤在 `SearchState` 中使用独立后台 `ModelContext` 执行，避免阻塞主线程打字与输入法组合。
- **非激活面板（焦点零打断）**：历史面板与 Quick Look 均承载于非激活式 `NSPanel`（`.nonactivatingPanel`），呼出、搜索、预览与粘贴全程不得抢占目标应用的输入焦点。
- **剪贴板自写隔离与相邻去重**：应用自身写入系统剪贴板（直接粘贴、色值复制、队列步进）必须附带 `OwnPasteboardWrite` 标记，供 `ClipboardMonitor` 识别跳过；采集端通过 `ClipFingerprint` 归一化 RTF/HTML 后执行**仅相邻去重**，不跨间隔吞掉重复复制。
- **大历史库性能边界**：禁止在常驻视图使用无上限全表 `@Query`。历史卡片流采用 SQLite `#Predicate` 下推与按页递增加载；`PanelCardGrid` 的 `LazyHGrid` 内必须保持未包裹的直接 `ForEach` 子视图，防止破坏惰性虚拟化导致全量同步实例化。
- **设计令牌与多语言**：共享尺寸、色彩、圆角与动画参数统一维护在 `Popback/Utilities/DesignTokens.swift`；新增或修改用户可见文案需同步维护 `Popback/Resources/Localizable.xcstrings`；图标源图位于 `design/AppIcon.svg`。
- **测试目标登记与隔离**：`project.yml` 的 `PopbackTests` 显式枚举参与测试编译的源文件，新增需被单测引用的源码文件时必须同步加入 `PopbackTests.sources`。所有测试必须使用独立命名 `NSPasteboard` 与内存或临时目录存储，严禁触碰用户真实剪贴板与本地数据库。

## 参考文档

- 本地构建、URL 命令与贡献说明：[CONTRIBUTING.md](./CONTRIBUTING.md)
- 签名、公证与发布验收清单：[docs/release.md](./docs/release.md)
