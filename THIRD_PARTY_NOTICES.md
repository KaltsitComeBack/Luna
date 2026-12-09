# 第三方声明

LumaView 的应用包使用 Apple 系统框架和 Swift 标准库。旧格式播放可在运行时加载用户提供并由 VideoLAN 签名的 VLC 3，其中 LibVLC 按 LGPL v2 或后续版本发布，插件条款随 VLC 分发。Luna 的应用包不包含 VLC、插件、FFmpeg 测试工具或样片。 [LibVLC 许可与插件说明](https://videolan.videolan.me/vlc/master/libvlc.html)全景透视着色器和视角计算改编自 Walter Hsu 的 360 Player for Mac。改编文件为 `Sources/LumaView/Panorama/PanoramaProjection.swift`，按 MIT 许可证分发。下表同时列出开发中的参考项目。许可证副本保留对应仓库的版权声明，便于维护时辨认上游条款。

| 项目 | 核对提交 | 上游许可文件 |
| --- | --- | --- |
| Flipic Lens | 2d5c6340 | [MIT](Docs/Licenses/Flipic.txt) |
| Fovea | 95923eed | [MIT](Docs/Licenses/Fovea.txt) |
| PixView | 288d309d | [MIT](Docs/Licenses/PixView.txt) |
| FlowVision | 8fadf435 | [GPL v3](Docs/Licenses/FlowVision.txt) |
| Micasa | fa86fbeb | [BSD 2-Clause](Docs/Licenses/Micasa.txt) |
| MViewer | ac73d088 | [MIT](Docs/Licenses/MViewer.txt) |
| ExifTool | 3d7a0538 | 作者按 Perl 相同条款授权，可选 Artistic 或 GPL。这里保留[仓库 LICENSE](Docs/Licenses/ExifTool.txt)，授权原文另见[调研记录](Docs/MetadataReferences.md) |
| 360 Player for Mac | ceb0e190 | [MIT](Docs/Licenses/360PlayerMac.txt) |

相关实现、固定版本源码链接和设计取舍见 [图片调研](Docs/ImageReferences.md)、[视频调研](Docs/VideoReferences.md)、[元数据调研](Docs/MetadataReferences.md) 和 [FlowVision 调研](Docs/Architecture.md)。Photos 和 QuickTime Player 分别作为交互和播放验收参考；应用未包含这些产品的任何源码或图像素材。
