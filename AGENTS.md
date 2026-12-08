# Luna 接管指南

## 产品和工作目录

- Luna 是面向 macOS 的本地图片与视频浏览器。从 Finder 打开单个文件后，继续浏览同层目录的媒体。文件保存在原处。
- 正式开发目录为本仓库 PicView。外置盘的 `/Volumes/Lexae NM620/_Temp/26.12.7/1_初版` 是原始交付归档。初始 Git 提交 `fe068f5` 对应原版。
- 应用显示名和应用包为 Luna，SwiftPM 目标名为 LumaView，Bundle ID 为 `local.lumaview.viewer`。部署目标为 macOS 26，优先验证 Apple Silicon。实机基线为 MacBook Air M4、24 GB、macOS 27.2.1、Xcode 27.2、Swift 6.4.2、macOS SDK 27.2。包清单为 Swift tools 5.9，当前使用 Swift 5 语言模式。

## 代码地图

- `Sources/FolderCore` 用系统 UTI 识别文件类型，负责同层扫描、自然排序和改名校验。
- `Sources/LumaView/App` 用 AppKit 管理应用、Finder 打开事件、窗口和菜单。 `Browser` 管理选择、目录状态和文件操作。 `Views` 用 SwiftUI 组合全窗画布、可调宽侧栏与按边缘触发的浮层。
- `Imaging` 用 ImageIO 和 Core Graphics 解码、缩放和缓存，并按需通过 VisionKit 在画布上选取识别文字。 `Playback` 用 AVFoundation 管理 AVPlayer 会话，普通视频由 AVPlayerLayer 显示。 `Inspector` 用 ImageIO、AVFoundation 和 Core Media 读取元数据并导出 JSON。
- `Panorama` 识别完整等距柱状媒体的照片 XMP 或视频球面元数据，支持手动切换，使用 Metal 与现有 AVPlayerItem 的原生输出渲染。设备、纹理缓存和着色器按需创建。
- `LivePhoto` 读取 iPhone 和华为的 LIVP，浏览时作为一个文件项。它复用图片画布和播放会话，当前项负责管理临时成员。
- `Tests` 包含 XCTest 及合成媒体生成器。 `Packaging` 和 `Scripts/build-app.sh` 定义应用包结构和临时签名。 `.github/workflows/macos.yml` 定义 macOS CI。

## 构建、运行和测试

在仓库根目录使用完整 Xcode 的工具链。用 `xcode-select -p` 和 `xcodebuild -version` 核对当前选择。Xcode 可直接打开根目录的 `Package.swift`。

需要 Apple Xcode MCP 时，在 Xcode 的 Settings → Intelligence 中启用 While Xcode is Open，打开 PicView 并按提示批准当前项目的访问。Codex 可用 `codex mcp add xcode -- /usr/bin/xcrun mcpbridge` 登记。如果工具列表未刷新，重新打开 PicView 的本地会话。项目级 `.codex/config.toml` 关闭连接共享，用于兼容当前 Codex 与 Xcode 27.2 的握手。升级客户端后，移除该设置前先验证 Xcode MCP 能正常列出和调用工具。终端构建和测试无需等待 MCP。

```sh
xcrun swift test
bash Scripts/build-app.sh
bash Scripts/run-app.sh
codesign --verify --strict --verbose=2 dist/Luna.app
```

Codex 的 Run 操作调用 `bash Scripts/run-app.sh`。脚本复用现有打包脚本，重启本仓库里的 `dist/Luna.app`。在本机验证 Finder 打开事件时使用该应用包。测试媒体用临时目录或可恢复副本，重命名和废纸篓测试只对副本执行。

安装正式试用版本时，使用 `bash Scripts/build-app.sh --install /Applications` 直接更新同一份应用。无需并存的测试应用包归档为 ZIP，避免出现在系统应用搜索里。图标源文件在 `Packaging/Luna.icon`，打包时由 Xcode 编译。

原版的无循环扩展 GIF 曾在两帧后继续播放。修复提交 `15f3e08` 保留了原断言，并覆盖有限重复与无限循环。 `BrowserModel.open` 还有跨并发边界传递 `URLResourceValues` 的 Swift 6 兼容警告。

原版 Release 应用包已通过本机 ARM64 链接与临时签名验证。界面验证覆盖合成 JPEG 的方向与同层排序、图片和 SDR MOV 之间的切换、损坏文件提示，还覆盖外置盘照片和 Dolby Vision MOV 的系统打开事件。原片已检验进度、暂停、定位及 Dolby Vision 标签。实际 HDR 显示效果与带声音样片的音画同步需要专门验收。

专项开发的稳定起点为 `5e7b306`（22 项）。性能测试记录和重复执行方案见 [Docs/Performance.md](Docs/Performance.md)。沉浸式 UI 专项以 `dffc1a0` 为基线，实机记录见 [Docs/ImmersiveUI.md](Docs/ImmersiveUI.md)。外置盘原片原地读取。实况原片验收以 `LUMAVIEW_LIVEPHOTO_SCRATCH_DIR` 指向外置盘上的独立工作目录，测试结束后清理。构建和样本统计放在仓库忽略的 `.build`。本机若将该目录链接到外接盘，构建前需要挂载该盘。

牵涉图片解码、元数据或视频播放时，同时参考 `Tests/MediaCompatibility.md` 的逐文件基线。合成兼容性用例随默认 XCTest 运行。设置 `LUMAVIEW_COMPATIBILITY_MEDIA_DIR` 可以启用本机真实素材的回归测试。

## 开发和交付

1. 从需求提炼可复现的操作和验收条件，检查 Git 状态并保留现有工作。用小范围修改推进，独立提交，便于比较和回退。
2. 优先使用 Apple 框架和现有模块。引入依赖或第三方源码前，核对实际收益、性能代价与分发许可。参考 `Docs/Architecture.md` 和 `THIRD_PARTY_NOTICES.md`。
3. 执行相关 XCTest，构建并启动实际应用包。通过 Computer Use 查看窗口和操作控件，按 `Docs/Acceptance.md` 检查 Finder、图片切换、视频生命周期、信息面板和错误恢复。
4. 报告应分别记录编译、测试、界面和手工验收结果。HDR、色彩、硬件解码、能耗、超大目录及 NAS 场景需用实机和各自素材验证。加入新功能之前，优先解决能稳定复现的基础问题。
