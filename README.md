# Catchbar

<p align="left">
  <img alt="Platform" src="https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Dependencies" src="https://img.shields.io/badge/Dependencies-0-2ea44f?style=flat-square">
  <img alt="App Sandbox" src="https://img.shields.io/badge/Personal%20Use-Non--Sandboxed-555555?style=flat-square">
</p>

**Catchbar** 是一款面向 macOS 14.0+ 的原生刘海屏截图管理灵动岛工具，使用纯 **Swift 6 + SwiftUI + AppKit** 构建，零第三方依赖，专为个人高效工作流打造，极致轻量。

---

## 核心特性

### 1. 刘海屏灵动岛（Notch Dynamic Island）
- **精准贴合物理刘海**：基于 `NSScreen.auxiliaryTopLeftArea` 与 `NSScreen.auxiliaryTopRightArea` 动态计算主屏幕物理刘海的真实宽度与高度；在外接显示器或无刘海 Mac 上自动回退为屏幕顶部居中的极细暗色胶囊触发条。
- **外接屏热插拔自适应**：监听 `NSApplication.didChangeScreenParametersNotification` 及系统唤醒事件，插拔显示器、切换主屏或变更分辨率时自动重算坐标。
- **无焦点悬浮窗架构**：自定义 `.borderless` + `.nonactivatingPanel` 的 `NSPanel`（层级高于菜单栏，支持 `.canJoinAllSpaces`、`.stationary`、`.fullScreenAuxiliary`），收起态完全穿透鼠标点击，展开交互时**绝不抢占当前前台 App 焦点**。
- **丝滑动画与防误触机制**：
  - 事件驱动热区监测（无任何 Timer 轮询），鼠标移入停留约 **135ms**（可在设置中调节）后再展开，移出后延迟 **250ms** 自动收回。
  - **悬停预感与触控板触感反馈**：鼠标进入热区等待展开期间，刘海微微扩张给予视觉预感；展开与拖拽落盘时提供细腻的触控板触感反馈（可在设置中关闭）。
  - **拖拽与右键菜单保护**：从灵动岛往外拖拽截图或打开右键菜单期间自动锁定展开态，操作结束后再恢复自动收回。
  - 纯黑背景（`#000000`）与物理刘海无缝融合，采用反凹顶角与 `.continuous` 连续曲率大圆角、Spring 弹性动效、卡片分段入场与极淡边框高光。

### 2. 零轮询系统截图监听与交互
- **自动读取系统截图路径**：自动解析 `com.apple.screencapture` 的 `location`（未配置时默认回退到 `~/Desktop`），并支持在设置中通过 `NSOpenPanel` 自定义监听目录。
- **纯事件驱动落盘校验**：通过 `DispatchSource.makeFileSystemObjectSource` 监听目录变动，过滤 macOS 截图先写隐藏临时文件再原子重命名的过程，并校验文件大小稳定与 `ImageIO` 头部完整性，支持 **PNG / JPG / HEIC / TIFF**，绝不读取半截未写完图片。
- **新截图自动探头**：新截图落地时灵动岛自动探头展示缩略图约 2 秒后收回；期间鼠标移入即顺滑过渡为完整展开态。
- **一站式快捷交互**：
  - **直接拖拽**：通过 AppKit `NSDraggingSource` + 懒加载 `NSPasteboardItemDataProvider`，可直接拖入微信、Slack、Notion、浏览器、Finder 等任意应用（同时提供文件 URL 与按需图像数据）。
  - **悬停快捷按钮 & 右键菜单**：一键复制到剪贴板（同时写入文件引用与图像数据）、点击调用系统 Quick Look 预览、在 Finder 中定位、移到废纸篓、一键清空面板列表（仅清展示，不删原文件）。
  - **拖完即删（可选）**：可在设置中开启「拖出成功后将原图移到废纸篓」，适合截图即用即弃。

### 3. 极致轻量化设计
- **纯菜单栏常驻**：`LSUIElement = YES`，不显示 Dock 图标，后台静默 CPU 占用接近 0%。
- **严格禁止加载原图位图**：所有缩略图与预览图均由 `actor ThumbnailGenerator` 在后台线程经 `ImageIO`（`CGImageSourceCreateThumbnailAtIndex`，关闭原图缓存）降采样生成，并通过带 **12MB 成本上限** 的 `NSCache` 管理。
- **收起态零冗余渲染与缓存清理**：灵动岛收起时立即卸载内部缩略图列表视图树，仅保留最近 3 张热缩略图并淘汰其余不可见缓存。

---

## 工程结构

```text
Catchbar/
├── Package.swift                                  # Swift 6 Package 清单（零外部依赖）
├── Resources/
│   └── Info.plist                                 # LSUIElement = true、非沙盒个人自用配置
├── scripts/
│   └── build-app.sh                               # Release 编译并打包签名 dist/Catchbar.app
├── Sources/Catchbar/
│   ├── App/
│   │   ├── CatchbarApp.swift                      # 应用入口（@main）
│   │   └── AppDelegate.swift                      # 菜单栏状态项、生命周期与系统事件协调
│   ├── Core/
│   │   ├── Notch/
│   │   │   ├── NotchGeometry.swift                # 物理刘海 / 外接屏胶囊坐标计算
│   │   │   ├── NotchWindowController.swift        # 无焦点 NSPanel 与点击穿透管理
│   │   │   ├── HoverMonitor.swift                 # 事件驱动悬停监测、防误触与拖拽锁定
│   │   │   └── QuickLookPreviewController.swift     # 系统 QLPreviewPanel 快速预览
│   │   └── Screenshots/
│   │       ├── ScreenshotWatcher.swift            # DispatchSource 零轮询目录监听
│   │       ├── ThumbnailGenerator.swift           # actor + ImageIO 降采样 + 有界 NSCache
│   │       └── ScreenshotStore.swift              # @Observable @MainActor 截图状态与操作
│   ├── Models/
│   │   ├── ScreenshotItem.swift                   # Sendable 截图元数据模型
│   │   └── AppSettings.swift                      # 持久化设置与 SMAppService 开机自启
│   └── Views/
│       ├── NotchIslandView.swift                  # 灵动岛主视图（收起 / 探头 / 展开）
│       ├── ScreenshotCardView.swift               # 缩略图卡片 + AppKit NSDraggingSource 桥接
│       └── SettingsView.swift                     # 原生极简设置面板
└── Tests/CatchbarTests/
    ├── NotchGeometryTests.swift                   # 刘海屏 / 外接屏 / 负坐标多屏测试
    └── ScreenshotPipelineTests.swift              # 原子落盘监听 / 降采样缓存 / 内存裁剪测试
```

---

## 环境要求
- **系统**：macOS 14.0 (Sonoma) 及以上
- **工具链**：Swift 6.0+（Command Line Tools 或 Xcode 16+ 均可直接编译）

---

## 编译、测试与运行

### 1. 编译并打包为独立应用 `Catchbar.app`（推荐）
```bash
git clone https://github.com/ccy631/Catchbar.git
cd Catchbar
chmod +x scripts/build-app.sh
./scripts/build-app.sh
```

构建完成后将生成 `dist/Catchbar.app`（已配置 `LSUIElement = true` 并完成本地 ad-hoc 签名）：

```bash
open dist/Catchbar.app
```

> **开机自启提示**：若需使用菜单栏或设置中的「开机自启（`SMAppService`）」，建议将 `dist/Catchbar.app` 拖入 `/Applications` 目录后再启动并勾选。

### 2. 运行单元测试
```bash
swift test
```

### 3. 开发模式直接运行
```bash
swift run
```

---

## 菜单栏与设置项
点击顶部菜单栏的相机图标即可快速操作：
- 暂停 / 恢复目录监听
- 更改截图监听目录（或恢复跟随系统 `com.apple.screencapture` 默认路径）
- 清空灵动岛面板列表（不删除磁盘原文件）
- 打开设置面板（调整保留展示数量上限 5–30 张、悬停防误触延迟 50–300ms、新截图自动探头开关）
- 开机自启 / 退出 Catchbar

---

## 个人自用说明
Catchbar 定位为个人自用效率工具，默认关闭 App Sandbox 以直接读取系统截图目录偏好及本地文件，无需繁琐的 Security-Scoped Bookmarks 授权流程。
