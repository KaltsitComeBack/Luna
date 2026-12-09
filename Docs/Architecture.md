# 工程结构

| 目录 | 职责 |
| --- | --- |
| Sources/FolderCore | 使用系统 UTType 判定图片和视频，浅层枚举和自然排序；校验改名目标 |
| Sources/LumaView/App | AppKit 生命周期、Finder 打开事件、透明标题区 NSWindow、系统菜单及外观持久化 |
| Sources/LumaView/Browser | 单窗口文件夹与选择状态、后台扫描和写操作、剪贴板、废纸篓及 Finder/预览集成 |
| Sources/LumaView/Views | SwiftUI 全窗画布、可调宽侧栏、LazyVStack 缩略图、边缘浮层和拖入入口 |
| Sources/LumaView/Imaging | ImageIO 降采样、朝向和帧读取、预览/海报缓存、AppKit 画布及手势坐标换算、按需 VisionKit 文字识别 |
| Sources/LumaView/Playback | AVPlayer 会话、观察者和查找定位、AVPlayerLayer 及播放控件，旧格式按需使用 LibVLC |
| Sources/VLCBridge | 动态连接用户提供的 VLC 3，桥接视频视图、只读探测和单帧海报 |
| Sources/LumaView/Inspector | 文件属性、图片主图/XMP、视频多轨格式描述、分组和 JSON |
| Tests | XCTest 测试和可重建的媒体样本 |
| Packaging、Scripts | Finder 注册、应用图标、Release 构建与本地签名 |

## 从 Finder 到首帧

`application(_:open:)`、文件对话框和拖拽都会调用 `BrowserModel.open`。在后台确认是文件还是目录。直接打开文件时先发布该文件，目录枚举与自然排序随后补齐左侧媒体栏；排序结果按 URL 保留当前选中项。切换文件夹会取消旧枚举，旧任务不会覆盖新窗口状态。完成初次枚举时不重新创建正在播放的视频。手动刷新时重新读取当前素材。

主画布与缩略图各有独立的解码并发限制和 NSCache，按解码后字节数计入成本。相同请求共享待返回结果；画布优先于相邻文件预读。放大后延迟请求更高档位，减少连续缩放带来的重复工作。具体像素预算、GIF 和慢卷行为见[图片技术记录](ImageReferences.md)。

选择视频时会新建或切换 AVPlayerItem。普通视频保持原轨道、首选变换和系统默认的逐帧 HDR 元数据处理。播放层不经过图片画布、Core Image 滤镜或软件转码。海报从 AVAssetImageGenerator 单独读取。退出播放时清理观察者、解绑 item 和 layer。这个设计使用 AVFoundation 的系统渲染能力，色彩和能耗仍取决于实际素材、系统和屏幕。[Apple 原生 HDR 播放](https://developer.apple.com/videos/play/wwdc2022/110565/?time=372) · [Dolby Vision 8.4 元数据](https://developer.apple.com/documentation/technotes/tn3145-hdr-video-metadata)

AVI、FLV、WMV 和 MP4 在原生预检或播放失败时，可直接用 VLC 3 读取原文件。LibVLC 的画面装入现有画布，沿用进度条、键盘、音量和速度控件。相关执行和停止在同一个后台队列，备用播放结束时释放播放项。视频详情或海报由各自原生接口优先读取，缺失时再借用 LibVLC，单帧海报保存在内存。没有配置可用的 VLC 3 时，原生播放照常可用。 [配置和实测矩阵](../Tests/VideoCompatibility/Report.md)

全景模式由文件元数据或用户切换启动。静态图用 ImageIO 构建单张纹理。视频在现有 AVPlayerItem 接入 AVPlayerItemVideoOutput，DJI 使用原分辨率 10 位双平面，CVMetalTextureCache 将 IOSurface 映射成 Metal 纹理。Metal 三角形片元执行投影。新帧和交互驱动呈现，暂停或不可见时停显示链路，文件切换时解绑旧输出并清纹理。普通画布使用原来各自的显示路径。 [实现和上游调研](VideoReferences.md)

信息面板由独立读取 actor 生成快照，先发布文件属性，再发布媒体字段。快速切换时旧请求通过任务取消与版本检查失效。面板隐藏时取消未完成的读取并释放报告。打开视频信息面板后才对符合条件的 HEVC 轨抽查压缩样本。识别动态 SEI 只说明素材带有该信号，显示依旧由原有 AVPlayerLayer 处理。

## 参考项目与取舍

界面采用单文件画布、纵向缩略图和就近的元数据入口。窗口管理、标题区、文件对话框与菜单使用 AppKit。顶部工具栏以窗口居中，底部控件相对画布居中，浮层只在出现时创建材质。[Microsoft 对 Photos 缩略图栏的说明](https://support.microsoft.com/en-gb/windows/apps/photos/changes-in-the-new-photos-app)

FlowVision 的文件系统扩展区分目录扫描与选中项处理，内存管理代码按目录记录最近访问次序。其数据模型还涵盖多种排序选项和目录状态。LumaView 只在内存中保留当前目录及有界媒体缓存，首版无需数据库。其 GPL 源码和 FFmpeg 依赖未纳入构建。[目录扫描](https://github.com/netdcy/FlowVision/blob/8fadf4358f28ab95f7f8a6d8e8ed643b22397616/FlowVision/Sources/ViewControllerExtension/FileSystem.swift#L36-L60) · [访问次序管理](https://github.com/netdcy/FlowVision/blob/8fadf4358f28ab95f7f8a6d8e8ed643b22397616/FlowVision/Sources/ViewControllerExtension/MemoryManagement.swift#L13-L35) · [数据模型](https://github.com/netdcy/FlowVision/blob/8fadf4358f28ab95f7f8a6d8e8ed643b22397616/FlowVision/Sources/Common/DataModel.swift)

## 扩展顺序

1. 继续扩展 HDR 色彩和全景格式的素材覆盖，用实测决定是否需要针对慢卷调整调度。现有基线、专项结果与测量方法见 [性能测试报告](Performance.md)。
2. 为超大扫描图增加瓦片或区域解码，再将画布中的比例、平移及旋转抽成可共享状态，即可扩展多图同步对比。写入式编辑建议从另存副本开始，专门测试 ICC、EXIF 方向和辅助图保留。
