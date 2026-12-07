# 元数据读取、来源与核对

## ExifTool 源码调研

核对版本为 `3d7a0538324e9b04aa8930201b007009491321d2`。ExifTool 把容器解析、标签定义和显示值转换放在不同模块。`QuickTime.pm` 的 `ProcessMOV` 按 atom 分派读取，`ProcessKeys` 解析容器中的键表。`Exif.pm` 处理 TIFF/EXIF 目录结构，`XMP.pm` 处理 XML/RDF 命名空间。查看陌生设备文件时，它能提供 Apple 框架没有公开的厂商标签。LumaView 独立实现系统框架读取，没有复制这些模块的代码或标签表。[QuickTime.pm](https://github.com/exiftool/exiftool/blob/3d7a0538324e9b04aa8930201b007009491321d2/lib/Image/ExifTool/QuickTime.pm) · [Exif.pm](https://github.com/exiftool/exiftool/blob/3d7a0538324e9b04aa8930201b007009491321d2/lib/Image/ExifTool/Exif.pm) · [XMP.pm](https://github.com/exiftool/exiftool/blob/3d7a0538324e9b04aa8930201b007009491321d2/lib/Image/ExifTool/XMP.pm)

作者 Phil Harvey 在 README 中授权按 Perl 相同条款发行，可选 Perl Artistic License 或 GPL。`META.json` 标为 `perl_5`，仓库根目录的 LICENSE 包含 GPLv3 文本。本版本没有打包 ExifTool、Perl 或其依赖。未来如需增加厂商 MakerNotes，可增加仅在用户选择时运行的 ExifTool 只读数据源，保留组名、重复键和来源，并按所选条款交付相应声明及许可证。[README 版权段落](https://github.com/exiftool/exiftool/blob/3d7a0538324e9b04aa8930201b007009491321d2/README#L171-L176) · [META.json](https://github.com/exiftool/exiftool/blob/3d7a0538324e9b04aa8930201b007009491321d2/META.json) · [LICENSE](https://github.com/exiftool/exiftool/blob/3d7a0538324e9b04aa8930201b007009491321d2/LICENSE)

## 字段如何产生

- **文件与图片。** 文件大小和日期来自文件系统。格式来自 ImageIO 实际识别的 UTI。编码尺寸和 EXIF 方向决定显示尺寸，比例为两边像素数约分后的结果。拍摄时间原样保留，相机记录了时区偏移时另行列出。色彩模型、配置文件名称及每分量位深来自 ImageIO 属性。GPS 保留设备记录的经纬度和方向。读取主图的 EXIF、TIFF、GPS、IPTC 等属性，以及系统公开的 XMP 标签路径。多页 TIFF、动画和含辅图的 HEIF 显示主图信息。[ImageIO 主图索引](https://developer.apple.com/documentation/imageio/cgimagesourcegetprimaryimageindex(_:)) · [XMP 枚举](https://developer.apple.com/documentation/imageio/cgimagemetadataenumeratetagsusingblock(_:_:_:_:))
- **视频与音频。** AVFoundation 异步读取时长、各视音轨、标称帧率、估计轨道码率、轨道和容器元数据。显示尺寸考虑轨道变换，编码尺寸来自 Core Media 格式描述。采样率和声道数来自音频流描述。首个 box 是常规 `ftyp` 时显示主品牌，早期 MOV 可能只显示系统文件类型。可变帧率视频显示轨道声明的标称值。[Apple 媒体元数据读取](https://developer.apple.com/documentation/avfoundation/retrieving-media-metadata)
- **HDR 与位深。** 读取格式描述中的原色、传递函数、矩阵及分量位深。缺少分量位深且存在有效 HEVC 配置记录时，读取 `hvcC` 的亮度与色度位深字段。遇到 Dolby Vision 配置 atom 或显式样本类型会显示 Dolby Vision。仅有 HLG 或 PQ 传递函数时分别标注 HLG、PQ。未解析逐帧动态元数据，无法使用这些字段测量屏幕实际亮度或判定正在使用的硬件解码器。[Apple TN3145](https://developer.apple.com/documentation/technotes/tn3145-hdr-video-metadata) · [BitsPerComponent](https://developer.apple.com/documentation/coremedia/kcmformatdescriptionextension_bitspercomponent)
- **浏览与导出。** 概览使用便于阅读的单位。原始字段保留系统键、层级路径、轨道或来源分组，支持按组、键和值搜索。JSON 包含 `path`、`summary`、`metadata`、`notes` 与 `truncated`，字段记录包含 `group`、`key`、`value`、`id`。值统一为便于复制的文本，二进制字段仅显示字节数。单文件最多保留 4,096 个原始字段，键和值的文本预算约 1 MB，单值上限 8,192 个字符，嵌套深度上限 20。达到预算时面板显示提示，JSON 保存截断标记。

## 用同一个文件核对

在安装了 ExifTool 的测试机上执行以下只读命令。对照时保留标签的组名，分别看编码尺寸和显示尺寸、文件日期和拍摄日期、视频轨与音频轨的码率。原始值与概览中的转换值可能使用不同单位。

```sh
exiftool -G1 -a -s -n -j "/路径/样片.HEIC" > /tmp/lumaview-image-reference.json
exiftool -G1 -a -s -n -j "/路径/样片.MOV" > /tmp/lumaview-video-reference.json
```

在面板搜索 `LensModel`、`DateTimeOriginal`、`ColorPrimaries` 及 `TransferFunction`。在有已知位置的照片上核对南北纬、东西经，使用去除 GPS 的拷贝确认位置随文件切换消失。使用保留原始 `dvvC` 的 iPhone 文件和纯 HLG 对照样本，检查各自的 HDR 标记；在缺少直接 Dolby Vision 标记的转封装样本上，记录实际公开的函数与原色。选择“导出全部信息为 JSON”并核对路径和当前文件一致，搜索过滤仅影响面板列表及复制。性能验收应另用本机素材，对照 QuickTime 和系统显示设置执行。
