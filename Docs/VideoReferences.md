# 视频播放与全景实现调研

## 当前实现

`VideoSession` 以异步 AVAsset 属性读取检查可播放性和视频轨道，将原始文件交给 AVPlayerItem。AVPlayer 持有时钟、音轨和播放状态。独立的 `MovieSurface` 把同一个 AVPlayer 接到 AppKit 视图的 AVPlayerLayer，使用等比显示。进度、音量、速度和错误提示位于 SwiftUI 层。切换或离开视频时暂停播放、取消准备任务、清理观察者并解绑旧素材。回调使用打开操作的编号判断所属文件。

苹果说明这条显示路径可以根据素材和设备自动播放 HDR，并对支持的 iPhone 杜比视界 Profile 8.4 内容进行处理。普通播放路径保留原视频及系统色彩处理，不经应用自定义像素格式转换。具体解码器由系统选择。应用只使用媒体文件里的信息描述 HDR 类型；显示器当前 EDR 余量、是否使用硬件解码及主观观感需要分别测量。[Apple HDR 技术说明](https://developer.apple.com/documentation/technotes/tn3145-hdr-video-metadata) · [WWDC22 原生 HDR 播放](https://developer.apple.com/videos/play/wwdc2022/110565/?time=458)

## 360 Player for Mac

核对版本 `ceb0e190`，MIT 许可证，版权归 Walter Hsu。项目将 AVURLAsset 装入 AVPlayerItem，并把 AVPlayer 作为 SceneKit 材质的 diffuse 内容。固定的正交相机对准铺满画面的平面。片元着色器从屏幕位置计算观察方向，再反算经纬度，从等距柱状投影纹理中采样。片元计算支持普通透视到立体投影的平滑过渡，还能选择上下或左右双目布局的一眼。这个版本启用了连续重绘，关闭多重采样。[设置与投影](https://github.com/walush2023/360PlayerMac/blob/ceb0e190a4f19862f3d3ab383146aae914775a78/Sources/Player360.swift#L102-L191) · [播放链路](https://github.com/walush2023/360PlayerMac/blob/ceb0e190a4f19862f3d3ab383146aae914775a78/Sources/Player360.swift#L262-L326) · [许可证](https://github.com/walush2023/360PlayerMac/blob/ceb0e190a4f19862f3d3ab383146aae914775a78/LICENSE)

鼠标拖动角速度随视场角和视图高度变化。水平方向环绕，垂直方向在两极附近限幅。滚轮和捏合调整视场角，宽视角时同时改变相机俯角和投影参数，产生“小行星”效果。这些代码展示了投影及交互实现，无法据此确定特定素材的硬解占用、功耗或 Dolby Vision 动态元数据在 SceneKit 材质路径上的呈现。[视角与输入处理](https://github.com/walush2023/360PlayerMac/blob/ceb0e190a4f19862f3d3ab383146aae914775a78/Sources/Player360.swift#L589-L642)

LumaView 首版提供平面播放。后续可在 `NativeVideoView` 内增加全景画面，将 `VideoSession.player` 传给新视图，保留现有时钟和控件；退出全景时解除材质绑定并停止连续重绘。应使用含接缝、地平线、极点标记和立体布局的样片验收投影，并单独验证 HDR 全景素材的输出。

## MViewer

核对版本 `ac73d088`，MIT 许可证，版权归 richardogcc。其 AppKit 窗口控制器为平面视频装配 AVPlayerView；全景模式采用贴有视频材质的球体，从球心调整相机视角。不同视图可以使用相同播放器。其图片加载器拆分预览与高分辨率缓存。这些分别为渲染器解耦和按显示尺寸解码提供了参考。[窗口与播放器](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/Sources/MViewer/ViewerWindowController.swift#L317-L349) · [球面投影](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/Sources/MViewer/SphericalVideo.swift#L55-L119) · [图片缓存](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/Sources/MViewer/MediaLoader.swift) · [许可证](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/LICENSE)

## Micasa

核对版本 `fa86fbeb`，BSD 2-Clause 许可证，署名 Sanxchep Sharma (Licasa) 和 Micasa contributors (macOS SwiftUI port)。ImageLoader 用 ImageIO 先读属性，再按显示尺寸解码；其动画加载器接受内存预算。MotionPhoto 把同名 Live Photo 视频与嵌入静态图的动态片段识别分开。若后续增加动态照片，应将图片与视频的关联放在文件识别层，交给播放器已有的资源生命周期处理。[图像读取](https://github.com/ImRIzo/micasa/blob/fa86fbeb97b27f19381dd26a284773f575b76ee7/Sources/Micasa/Imaging/ImageLoader.swift) · [动态照片](https://github.com/ImRIzo/micasa/blob/fa86fbeb97b27f19381dd26a284773f575b76ee7/Sources/Micasa/Media/MotionPhoto.swift) · [许可证](https://github.com/ImRIzo/micasa/blob/fa86fbeb97b27f19381dd26a284773f575b76ee7/LICENSE)

上述三项均为设计研究，交付的播放器源码为独立实现，构建不依赖这些仓库。

## macOS 集成测试

在工程根目录执行 `swift test --filter MediaIntegrationTests`。测试会在独立临时目录写入样本并在结束时清理。生成 MOV 需系统 H.264 编码器。当前交付环境对以下测试做了语法检查，实际运行结果需在 macOS 取得。

| XCTest 用例 | 样本与断言 |
| --- | --- |
| `testOrientedJPEGMetadataAndThumbnail` | 由 ImageIO 写入带方向 6、ISO 200、1/125 秒和相机型号的 32 × 16 JPEG。检查纵向显示尺寸、缩略图方向与尺寸上限、JSON 字段及 GPS 缺失时的展示。 |
| `testSDRMovieMetadataPosterAndPlayerLifecycle` | AVAssetWriter 生成 128 × 96、12 帧、1 秒的 BT.709 H.264 MOV。检查视频编码、显示尺寸、缩略图、时长，并在请求不存在的文件后立即打开有效文件，检查播放器就绪、定位、速度、音量、静音与关闭解绑。 |
| `testCorruptMovieReportsFailureAndCloses` | 用无效内容生成 MOV，检查播放准备失败时向界面提供错误。 |

上述样本用于自动化回归。杜比视界亮度、硬件解码、每帧呈现和长期功耗仍需用真实 iPhone 原片在目标屏幕上与 QuickTime 进行对照。
