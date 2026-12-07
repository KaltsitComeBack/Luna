# 图片浏览实现参考

以下链接固定到调研时读取的提交。项目内的图像代码独立编写，仅调用系统框架。

| 项目及版本 | 源码观察 | LumaView 中的选择 |
| --- | --- | --- |
| Flipic Lens · `2d5c6340` · [MIT](https://github.com/xmasdong/flipic/blob/2d5c6340f244463af85ea9a604284e80e41d49c9/LICENSE) | [ZoomableImageView](https://github.com/xmasdong/flipic/blob/2d5c6340f244463af85ea9a604284e80e41d49c9/Sources/Photoview/ZoomableImageView.swift) 在 AppKit 中围绕指针缩放。[ExtDiskCache](https://github.com/xmasdong/flipic/blob/2d5c6340f244463af85ea9a604284e80e41d49c9/Sources/Photoview/ExtDiskCache.swift) 为慢卷建立本地有界持久化预览，以文件版本区分缓存。 | 采用 AppKit 手势和光标锚点。第一版仅设置内存缓存。网络卷重启后的冷启动应单独评估。 |
| Fovea · `95923eed` · [MIT](https://github.com/RainGiving/Fovea/blob/95923eeda0daf082ac4f1f5aba2eccd0e633ac20/LICENSE) | [ImageCache](https://github.com/RainGiving/Fovea/blob/95923eeda0daf082ac4f1f5aba2eccd0e633ac20/Sources/FoveaCore/Decode/ImageCache.swift) 合并相同版本的并发请求，并按解码成本淘汰。[ThumbnailProvider](https://github.com/RainGiving/Fovea/blob/95923eeda0daf082ac4f1f5aba2eccd0e633ac20/Sources/FoveaApp/FolderBrowser/ThumbnailProvider.swift) 限制缩略图并发数。 | 画布与底栏使用独立并发限额。相邻预加载与当前预览共用尺寸和队列，以复用解码结果。 |
| PixView · `288d309d` · [MIT](https://github.com/nsobhan/PixView/blob/288d309d2b5bd32104196b8033ef7d07878ca175/LICENSE) | [ImageIOSupport](https://github.com/nsobhan/PixView/blob/288d309d2b5bd32104196b8033ef7d07878ca175/Sources/PixView/ImageIOSupport.swift) 从 ImageIO 读取解码类型并处理 EXIF 朝向。[FilmStrip](https://github.com/nsobhan/PixView/blob/288d309d2b5bd32104196b8033ef7d07878ca175/Sources/PixView/FilmStrip.swift) 使用横向 NSCollectionView，选中变化时滚动到相应位置。 | 使用 ImageIO 输出已校正朝向的 CGImage，缩放计算使用校正后的原图宽高。底栏海报由同一数据管线提供。 |

## 解码和显示边界

首次预览的长边上限为 2048 像素，窗口尺寸或缩放超出该档位时按需加载 3072、4096、6144 或 8192 像素。每幅预览同时受 3200 万像素上限约束。超过上限时仍可放大到源文件的 100% 比例，细节受采样分辨率限制。后续如需完整查看超大扫描图，可增加区域解码或瓦片渲染。画布保留 CGImage 的色彩空间，由系统图形上下文完成显示转换。静态 HDR 增益图和浮点 EDR 输出尚待专门验证。[ImageIO 缩略图 API](https://developer.apple.com/documentation/imageio/cgimagesourcecreatethumbnailatindex(_:_:_:))

主画布和底栏各自最多同时处理 2 和 3 个请求。NSCache 成本目标分别为 256 MiB 和 48 MiB，条目上限分别为 24 和 768；系统决定具体淘汰时机。这些数字不代表进程总内存上限。GIF 动画按需解码单帧，动画帧长边上限为 2048。超慢存储卷上已开始的系统解码可能仍需完成，新选择会丢弃过期结果。影片海报独立于播放通路，AVAssetImageGenerator 应用轨道的显示变换，时长缺失时只显示播放图标。[AVAssetImageGenerator](https://developer.apple.com/documentation/avfoundation/avassetimagegenerator)
