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

## 连续翻图与内存压力

主图继续使用 2048 像素的预览档。当前项优先，邻图按翻图方向依次预读。相邻预读请求间隔小于 90 毫秒时，第一张预读完成后再等 150 毫秒才启动另一侧的预读，新的选择会取消等待。两条画布解码通道均忙时，前台请求可直接复核缓存中的文件版本并返回已解码的画面。已启动的 ImageIO 调用可能继续执行，完成时已经没有等待者的结果不再写入缓存。

画布分别记录已显示的分辨率档位和待处理的目标档位。目标降到当前画面能够满足的范围时取消待处理请求。达到解码上限的缩放操作等待 40 毫秒，其余高清档位等待 100 毫秒。收到系统内存压力警告或严重压力事件时，清空两个缓存并暂停预读，画布和缩略图缓存目标分别降至 64 和 12 MiB。压力恢复正常时还原预算，当前画面保留在画布中。

实况照片先校验并解包静态成员。静态成员就绪后延迟 250 毫秒准备动态成员，提前按住空格或点击实况会跳过等待。两次读取使用同一个已打开的归档，避免文件被原子替换后错配。松键会撤销长按播放意图，切换文件会取消准备并清理临时成员。视频成员校验失败时仍可查看有效静态图。
