# 视频播放与全景实现调研

## 当前实现

`VideoSession` 以异步 AVAsset 属性读取检查可播放性和视频轨道，将原始文件交给 AVPlayerItem。AVPlayer 持有时钟、音轨和播放状态。独立的 `MovieSurface` 把同一个 AVPlayer 接到 AppKit 视图的 AVPlayerLayer，使用等比显示。进度、音量、速度和错误提示位于 SwiftUI 层。切换或离开视频时暂停播放、取消准备任务、清理观察者并解绑旧素材。回调使用打开操作的编号判断所属文件。

苹果说明这条显示路径可以根据素材和设备自动播放 HDR，并对支持的 iPhone 杜比视界 Profile 8.4 内容进行处理。普通播放路径保留原视频及系统色彩处理，不经应用自定义像素格式转换。具体解码器由系统选择。应用只使用媒体文件里的信息描述 HDR 类型；显示器当前 EDR 余量、是否使用硬件解码及主观观感需要分别测量。[Apple HDR 技术说明](https://developer.apple.com/documentation/technotes/tn3145-hdr-video-metadata) · [WWDC22 原生 HDR 播放](https://developer.apple.com/videos/play/wwdc2022/110565/?time=458)

## 360 Player for Mac

已通读固定提交 `ceb0e190a4f19862f3d3ab383146aae914775a78` 的应用源码 `Sources/Player360.swift`（1637 行），并核对 Info.plist、构建脚本、CI 和 MIT 许可证。该提交构建的是 1.1.0。对照数据来自这份本机编译的 arm64 应用。 [固定版本源码](https://github.com/walush2023/360PlayerMac/blob/ceb0e190a4f19862f3d3ab383146aae914775a78/Sources/Player360.swift) · [许可证](Licenses/360PlayerMac.txt)

- **解码和纹理。** 上游以 AVURLAsset 创建 AVPlayerItem，直接把 AVPlayer 交给 SceneKit diffuse 材质。解码、音频时钟和同步由 AVFoundation 管理。SceneKit 接收像素的内部路径在公开源码以外，源码不能给出色彩映射、零拷贝或硬件解码的独立证明。
- **投影。** 正交相机面对覆盖画面的平面。SceneKit 片元修饰器先由屏幕坐标生成相机方向，再应用俯仰与偏航，通过 atan2 与 acos 得到经纬 UV。S 方向重复，T 方向钳位，禁用会破坏接缝的普通 mip 选择。上游还支持立体投影过渡与双目纹理的一眼显示。LumaView 复用其中的透视数学和视角控制，移植到 Metal 的全屏三角形。
- **刷新和生命周期。** 上游让 SCNView 持续重绘，视频材质随 AVPlayer 更新，单一全屏平面可关闭 MSAA。切换时暂停旧播放器并清 KVO、时间和通知观察者。图片在后台用 ImageIO 解码，generation 抛弃过期结果。裁剪、帧步进、截图、输出和独立播放界面留在参考应用。
- **LumaView 路径。** 同一 AVPlayerItem 同时提供 transport 和音频，仅在全景视图存活期间接入 AVPlayerItemVideoOutput。DJI 的 Rec.709 视频以原分辨率 10 位双平面送入 CVMetalTextureCache，由 IOSurface 映射成两个 Metal 纹理。Y′CbCr 转换和投影在同一片元阶段。其他视频使用 AVFoundation 的 BGRA 输出。macOS 14.0 起可用的视图显示链路检查新帧，常规播放在每次有新视频帧时才提交，静态图与暂停响应输入或定位时提交。窗口不可见时停止显示链路，离开全景时移除输出并清理视频纹理。
- **框架取舍。** SceneKit 的 AVPlayer 材质便于复现上游且实机流畅，Apple 自 WWDC25 起将其转入维护。RealityKit 的实体、相机和材质管理适合多物体三维场景。本功能只需要一次经纬采样，原生 Metal 能直接规定帧提交和缓冲区寿命，同时保留上游投影数学。当前工程新增一个系统框架路径，无外部运行依赖。 [Apple SceneKit 与 RealityKit](https://developer.apple.com/videos/play/wwdc2025/288/) · [Apple AVPlayerItemVideoOutput](https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput)

全景自动检测接受 GPano 等距柱状照片、Google Spherical Video V1 轨道 UUID 和单目全幅 Spherical Video V2 `sv3d/proj/equi`。2:1 是完整照片球面的条件之一，用户可通过全景菜单手动切换。HDR 全景的颜色单独验收。 [GPano 字段](https://developers.google.com/streetview/spherical-metadata) · [Spherical Video V1](https://github.com/google/spatial-media/blob/master/docs/spherical-video-rfc.md) · [Spherical Video V2](https://github.com/google/spatial-media/blob/master/docs/spherical-video-v2-rfc.md)

## MViewer

核对版本 `ac73d088`，MIT 许可证，版权归 richardogcc。其 AppKit 窗口控制器为平面视频装配 AVPlayerView；全景模式采用贴有视频材质的球体，从球心调整相机视角。不同视图可以使用相同播放器。其图片加载器拆分预览与高分辨率缓存。这些分别为渲染器解耦和按显示尺寸解码提供了参考。[窗口与播放器](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/Sources/MViewer/ViewerWindowController.swift#L317-L349) · [球面投影](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/Sources/MViewer/SphericalVideo.swift#L55-L119) · [图片缓存](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/Sources/MViewer/MediaLoader.swift) · [许可证](https://github.com/richardogcc/MViewer/blob/ac73d088291dbdcf51740d258b30d895e606b439/LICENSE)

## Micasa

核对版本 `fa86fbeb`，BSD 2-Clause 许可证，署名 Sanxchep Sharma (Licasa) 和 Micasa contributors (macOS SwiftUI port)。ImageLoader 用 ImageIO 先读属性，再按显示尺寸解码；其动画加载器接受内存预算。MotionPhoto 把同名 Live Photo 视频与嵌入静态图的动态片段识别分开。若后续增加动态照片，应将图片与视频的关联放在文件识别层，交给播放器已有的资源生命周期处理。[图像读取](https://github.com/ImRIzo/micasa/blob/fa86fbeb97b27f19381dd26a284773f575b76ee7/Sources/Micasa/Imaging/ImageLoader.swift) · [动态照片](https://github.com/ImRIzo/micasa/blob/fa86fbeb97b27f19381dd26a284773f575b76ee7/Sources/Micasa/Media/MotionPhoto.swift) · [许可证](https://github.com/ImRIzo/micasa/blob/fa86fbeb97b27f19381dd26a284773f575b76ee7/LICENSE)

LumaView 的投影文件保留 360 Player for Mac 的署名。各参考仓库均无需在构建时下载。

## macOS 集成测试

在工程根目录执行 `swift test --filter MediaIntegrationTests`。测试会在独立临时目录写入样本并在结束时清理。生成 MOV 需系统 H.264 编码器。当前交付环境对以下测试做了语法检查，实际运行结果需在 macOS 取得。

| XCTest 用例 | 样本与断言 |
| --- | --- |
| `testOrientedJPEGMetadataAndThumbnail` | 由 ImageIO 写入带方向 6、ISO 200、1/125 秒和相机型号的 32 × 16 JPEG。检查纵向显示尺寸、缩略图方向与尺寸上限、JSON 字段及 GPS 缺失时的展示。 |
| `testSDRMovieMetadataPosterAndPlayerLifecycle` | AVAssetWriter 生成 128 × 96、12 帧、1 秒的 BT.709 H.264 MOV。检查视频编码、显示尺寸、缩略图、时长，并在请求不存在的文件后立即打开有效文件，检查播放器就绪、定位、速度、音量、静音与关闭解绑。 |
| `testCorruptMovieReportsFailureAndCloses` | 用无效内容生成 MOV，检查播放准备失败时向界面提供错误。 |

上述样本用于自动化回归。杜比视界亮度、硬件解码、每帧呈现和长期功耗仍需用真实 iPhone 原片在目标屏幕上与 QuickTime 进行对照。
