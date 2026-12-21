# Luna

<p align="center">
  <img src="Packaging/Luna.icon/Assets/Artwork.png" alt="Luna 应用图标" width="160" />
</p>

Luna 是面向 Apple Silicon 的原生 macOS 本地图片与视频浏览器。从 Finder 打开一张照片或一段视频，即可在同一窗口浏览它所在文件夹的媒体。界面使用简体中文，包含贯穿标题区的主画布、可隐藏的左侧媒体栏、右侧详细信息和上下边缘浮层。文件始终保存在原位置。

## 界面预览

<table>
  <tr>
    <td align="center">
      <img src="Docs/Screenshots/main-toolbar.jpg" alt="Luna 主界面与顶部工具栏" width="300" />
      <br />
      主界面与顶部工具栏
    </td>
    <td align="center">
      <img src="Docs/Screenshots/video-playback.jpg" alt="Luna 视频播放控制" width="300" />
      <br />
      视频播放控制
    </td>
    <td align="center">
      <img src="Docs/Screenshots/live-text.jpg" alt="Luna Live Text 识别" width="300" />
      <br />
      Live Text 识别
    </td>
  </tr>
</table>

## 在 Mac 上构建和安装

需要 macOS 26 或更高版本、含 macOS 26 SDK 或更高版本的 Xcode。SwiftPM 包使用 Swift 5 语言模式。在 M4 Mac 上用原生终端执行即可构建 arm64 版本。在解压后的 `LumaView` 目录运行以下命令。

```bash
bash Scripts/build-app.sh --install
open "$HOME/Applications/Luna.app"
```

脚本使用 Release 配置构建，用 Xcode 的 Icon Composer 资源生成原生图标，并进行本地 ad-hoc 签名。默认输出到 `dist/Luna.app`。使用 `--install` 时直接输出到当前用户的「应用程序」文件夹。需要更新系统「应用程序」里现有的 Luna 时，用 `bash Scripts/build-app.sh --install /Applications` 安装到同一位置。脚本没有第三方包下载步骤。

打开 Xcode 调试时，选择「File → Open」并选中 `Package.swift`，选择 LumaView 和 My Mac。也可用 `swift run LumaView "/完整路径/图片.heic"` 调试指定文件。测试 Finder 文件关联请使用脚本生成的应用包。在 Finder 的「打开方式」中选择 Luna。若要让某类文件默认双击打开它，在「显示简介 → 打开方式」中选 Luna 并点「全部更改」。

## 浏览与操作

| 操作 | 入口 |
| --- | --- |
| 打开文件或文件夹 | ⌘O、工具栏文件夹按钮、Finder 打开方式、拖到窗口 |
| 上一个 / 下一个 | ← / →、↑ / ↓、纵向缩略图 |
| 左侧媒体栏 | 指针靠近窗口左边缘时浮出，移开后自动收起。也可用 ⌥⌘S 或顶部工具栏按钮临时显示，拖动右边缘调整宽度 |
| 浮层 | 指针靠近窗口顶部或画布底部，也可用 ⌥⌘T / ⌥⌘B。使用原生 Liquid Glass |
| 放大、缩小、移动 | 滚轮或双指捏合，以指针为中心缩放。拖动放大后的图片可平移 |
| 适应窗口 / 实际像素 | ⌘0 / ⌘1；双击图片可在两种模式间切换 |
| 顺时针旋转 / 编辑 | ⌘] 旋转当前视图；「文件」菜单可用系统「预览」打开原文件。外部保存后按 ⌘R 重读 |
| 复制、重命名、显示原文件 | ⇧⌘C 复制可粘贴到 Finder 的文件；⇧⌘R 重命名；⇧⌘F 在 Finder 中显示 |
| 移至废纸篓 | ⌘⌫ 或「文件」菜单，有文件名确认 |
| 详细信息 | ⌘I 或工具栏侧栏按钮。拖动分隔线调整宽度；显示完整文件名和路径。面板菜单支持复制文件名、复制路径、Finder 定位与导出 JSON |
| OCR | ⇧⌘T 或顶部文字识别按钮。静态图可在画布选择、复制识别文字，Esc 关闭 |
| 视频 | 打开后自动播放，空格播放或暂停。W 后退 3 秒，D 快进 3 秒，暂停时同样可用。也可拖动进度条定位，调整音量和 0.5–2× 速度 |
| 实况照片 | iPhone 和华为 `.livp` 作为一个文件浏览。靠近画布底部，点「实况」播放一次，或按住空格播放、松开回到静态图 |
| 全屏、外观 | ⌃⌘F 或窗口绿色按钮。视频也支持双击全屏。「显示」菜单可选跟随系统、浅色或深色 |

文件夹使用 Finder 风格的自然顺序，跳过隐藏项和子文件夹。一次打开多个文件时，从第一个文件所在的文件夹开始。右侧面板中「概览」为常用字段，「原始字段」为系统公开的标签和值。JSON 导出两者以及读取提示。

实况静态图保留原始成员和 EXIF，并使用与已验收动态成员一致的 SDR 显示路径。信息面板会标记可识别的 HDR 增益图。播放入口使用原生 Liquid Glass 按钮。

## 首版范围

| 模块 | 工程中已实现 | 当前边界 |
| --- | --- | --- |
| 图片 | ImageIO 解码、EXIF 方向、分级预览、色彩配置随 CGImage 传递、Retina 像素缩放、GIF 逐帧播放 | JPEG、PNG、HEIC、WebP、TIFF、BMP、GIF 及 RAW 的可解码范围随系统而变。多页 TIFF 取主图，动画 WebP 取静态预览 |
| SVG | 支持静态 SVG、透明背景和缩略图。适应窗口时可放大，缩放时按需重新绘制。详情显示原始尺寸与 viewBox | ⌘1 按 AppKit 解析的逻辑尺寸显示。字体和效果取决于系统渲染支持，动画与交互不播放 |
| 大文件 | 画布与缩略图独立队列，合并重复请求，相邻两张静态图片预加载；NAS 扫描在后台进行 | 单张静态显示最多 3200 万像素、长边最多 8192 像素；超过上限的图片可按原图尺寸缩放，极细节仍来自采样图。目录完整排序后才有前后导航 |
| 视频 | AVFoundation、AVPlayer 与 AVPlayerLayer 直接连接，由系统选择解码路径；保留系统对 HDR/SDR 与逐帧元数据的处理 | 系统可播的格式优先走原生路径。AVI、FLV、WMV 及部分 MP4 可在原生拒播后使用可选的 VLC 3。 [安装配置与兼容性实测](Tests/VideoCompatibility/Report.md) |
| 360° 全景 | 全幅单目等距柱状照片和视频。元数据自动识别，也可从顶部全景菜单切换。支持拖动、捏合或滚轮缩放和重置 | DJI 8K 经 AVFoundation 同一路播放会话输出到 Metal。普通视频继续走系统画面。 |
| 专业信息 | 文件、拍摄、GPS、EXIF/IPTC/XMP、各视音轨、编码与色彩标签，支持搜索、复制及 JSON | 显示 SDR、PQ、HDR10、HLG、Dolby Vision。展开视频面板可抽查 HEVC，报告 CUVA HDR Vivid 或 HDR10+ 信号 |
| 文件操作 | Finder 打开、复制、重命名、废纸篓、Finder 定位、外部编辑 | 单窗口；外部改名或覆盖后按 ⌘R。部分 NAS 卷没有可用废纸篓，操作失败时显示系统错误 |
| 后续功能 | 播放时钟和显示视图独立，可为同一播放器增加全景投影输出 | 全景、内置裁剪/编辑写回、并排对比与同步缩放、逐帧视频截图、RAW 专用解码尚待开发 |

## 验证状态

应用包已在 MacBook Air M4 上构建并通过签名验证。实机兼容性、帧表现和待验收项目见 [媒体兼容性矩阵](Tests/MediaCompatibility.md) 与 [性能测试报告](Docs/Performance.md)。沉浸式布局与 OCR 验收见 [UI 专项记录](Docs/ImmersiveUI.md)。

```bash
xcrun swift test
bash Scripts/build-app.sh
open -a "$PWD/dist/Luna.app" "/完整路径/iPhone原片.MOV"
```

XCTest 覆盖目录筛选与自然排序、改名规则、图像方向、采样、GIF、缓存和视频生命周期。JPEG 和 SDR MOV 测试素材由测试程序生成。仓库附 macOS CI 工作流，推送到启用 Actions 的仓库后可构建并保存应用包。HDR 验收要另备真实 iPhone 杜比视界原片。

- [Mac 实机验收步骤与结果记录表](Docs/Acceptance.md)
- [模块结构与技术选型](Docs/Architecture.md)
- [图片源码调研](Docs/ImageReferences.md) · [视频及 360° 投影调研](Docs/VideoReferences.md) · [元数据字段与 ExifTool 对照](Docs/MetadataReferences.md)
- [第三方声明及许可证](THIRD_PARTY_NOTICES.md)
