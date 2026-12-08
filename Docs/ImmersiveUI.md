# 沉浸式 UI 实机记录

稳定版 `dffc1a0`，开发分支 `codex/immersive-ui`。本轮用 MacBook Air M4（24 GB、macOS 27.2.1、Xcode 27.2）与内屏接交流电测试。应用名称与图标沿用原工程。

## 实现范围

- AppKit 使用带标题的 `fullSizeContentView`、透明标题栏、隐藏标题及 NSHostingController 安全区配置。系统负责原生窗口按钮、最小化和缩放。窗口空白顶部支持拖动。真正的全屏用系统 `toggleFullScreen`，macOS 按屏幕和摄像头安全区布置内容。全屏菜单栏与窗口按钮由系统控制，刘海两侧没有另建窗口。 [AppKit 内容视图](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/fullsizecontentview) · [NSScreen 安全区](https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets)
- 顶部 Liquid Glass 工具栏相对整个窗口居中。底部控件相对画布居中。两条边缘独立跟踪事件，离开后延迟 650 ms，拖动中不触发新浮层，拖动滑块时保持显示。浮层按需创建，隐藏时不改变底层画布布局。键盘入口为 ⌥⌘T / ⌥⌘B。macOS 14/15 使用系统材质。 [Apple Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
- 左侧媒体栏使用纵向懒加载和原有异步缩略图缓存，宽度可调且能完全隐藏。右侧详情每次启动默认关闭，打开后按选中媒体读取报告。文件名、路径及复制和 Finder 定位集中在这里。全屏入口保留在原生窗口操作和系统菜单。
- OCR 在显式启用后才运行。VisionKit 对静态画布生成原生文字选区，按当前图片显示区域定位。切换文件、旋转或播放实况时撤下结果。不支持交互式 VisionKit 的系统设备可用 Vision 获取可选文本。 [Apple VisionKit 自定义图像选区](https://developer.apple.com/documentation/visionkit/imageanalysisoverlayviewdelegate)

## 界面与回归验收

| 场景 | 实机记录 |
| --- | --- |
| 原生窗口和全屏 | AppKit 可访问性树提供关闭、缩放、最小化按钮。系统快捷键进入和退出原生全屏，全屏窗口截图宽度 3420 px。Computer Use 录屏时 macOS 可能在左上角展示紫色分享指示器。 |
| 自动浮层 | 合成图上显示居中顶部条。合成电影暂停于同一位置，开关底部条的截图尺寸均为 1680 × 980，抽样区域 RGB 平均差 0.002/255。静态图开关顶部条的相同抽样平均差 0.027/255。 |
| 侧栏和文件操作 | 左栏实际从 148 拖宽到 196 pt，确认纵向键盘切换、隐藏和恢复。右栏展示完整路径，复制文件名后粘到搜索框核对，菜单保留复制路径和 Finder 定位。 |
| OCR | 合成文字图上用 VisionKit 双击选中字词后复制，搜索框粘贴结果为 `LUMA-2048`。切换图片取消旧识别任务。 |
| 两种外观 | 浅色和深色均有实机截图，应用恢复跟随系统。 |
| 自动化 | 默认 XCTest 执行 27 项，其中 7 项按设计等待外接盘。指定外接盘素材后 27 项全部通过。 |
| 构建 | arm64 Release 通过本地严格签名，部署目标 macOS 14。macOS 14/15 样式回退经可用性检查，实机截图来自 macOS 27。 |

提供默认浏览、顶部工具栏、底部播放、右栏文件操作、左右侧栏、原生全屏、OCR 及深色外观截图。截图使用临时生成的独立测试媒体。真实测试原片直接从外接硬盘读取。

## 与稳定版的性能对照

两版使用同一台机器、同一 840 × 490 pt 窗口、同一外接盘原片。按旧版／新版交替运行，各场景启动后等待 2 秒，再用 `top` 取 5 个 1 秒间隔。下表是各版本 3 轮的中位数，CPU 为单逻辑核百分比，内存为进程物理占用。记录包含窗口初始化后短时波动。DJI 全景单独用 8 个间隔和 Instruments Game Performance 追踪。

| 场景 | dffc1a0 CPU / 内存 | UI 版 CPU / 内存 |
| --- | ---: | ---: |
| 启动后空窗口 | 0.00% / 28 MiB | 2.80% / 25 MiB |
| 大 JPEG `IMG_7188.jpg` | 0.18% / 88 MiB | 3.00% / 66 MiB |
| 4K 华为 HDR Vivid | 8.46% / 64 MiB | 5.44% / 47 MiB |

启动后 2 秒的短窗内，新版个别空窗口和 JPEG 轮次出现 CPU 峰值。再以同样方法分别启动空窗口，等待 10 秒后采样 8 秒，旧版为 0.087% / 28 MiB，新版为 0.062% / 23 MiB。JPEG 第三轮为 0.18% / 88 MiB 和 0.16% / 81 MiB。当次 JPEG 对照的 CPU 波动无法用三次样本分离成固定开销与短时波动。

DJI 8K 两版共用原生 10 位输入。新版视口使用侧栏旁的全高画布，实际投影区域与基线不同。首轮追踪发现 SwiftUI 布局会请求绘制未发生变化的 Metal 画面，新版观察到约 35.28 次命令提交/秒，超过 25 fps 源帧率。代码限制提交条件为新帧、视角变化、视口尺寸变化或显式重绘。

| DJI 8K 指标 | dffc1a0 | UI 版修正后 |
| --- | ---: | ---: |
| 8 秒进程 CPU / 内存 | 10.15% / 129 MiB | 7.03% / 115 MiB |
| 输入纹理 | 7680 × 3840 | 7680 × 3840 |
| Metal 输出视口 | 1680 × 572 | 1372 × 980 |
| Metal 命令提交/秒 | 25.03 | 25.01 |
| 呈现回调/秒 | 25.08 | 24.99 |
| 片元阶段耗时中位数 / P95 | 0.627 / 0.902 ms | 0.597 / 0.859 ms |
| 片元阶段累计耗时占追踪区间 | 1.56% | 1.56% |

GPU 数据来自各一次短追踪的应用片元阶段，范围不含系统合成器和视频解码服务。呈现回调衡量画面提交后的可见节奏，整段解码掉帧率需另行测量。可使用仓库 `Scripts/performance-sample.sh` 与 Instruments Game Performance 重跑，原始追踪保存在 Git 忽略的 `.build/ui-performance/`。16 个原始媒体的 SHA-256 与样本基线一致。
