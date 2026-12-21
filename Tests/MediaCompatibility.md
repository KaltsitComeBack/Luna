# LumaView 媒体格式兼容性基线

## HDR 与全景复测 · 2026-12-08

本节更新稳定提交 `5e7b306` 后的状态。下方逐文件记录保留初版历史。测试直接打开外置盘原文件，LIVP 验收在外置盘临时目录解包。H.265 信号由只读 AVAssetReader 抽样，普通视频仍走 AVPlayerLayer。

| 文件 ID | 当前识别与播放结果 |
| --- | --- |
| I03、I04 | iPhone 和华为原包分别作为一个实况项目。真实兼容性用例覆盖原包读取、播放结束、松键与选择切换。 |
| G01–G06 | 四个真实循环样片及无扩展、显式无限、有限重复三类语义通过对应 XCTest。 |
| V01 | 华为 MP4 原生播放通过。信息面板报 HDR Vivid 和 CUVA v1（HEVC SEI／T.35）。历史 120 个压缩样本中 119 个含信号。 |
| V02 | 4K60 杜比视界文件通过原生播放与 Dolby Vision 标签回归。 |
| V03 | PQ、BT.2020、静态母版及内容亮度信号识别为 HDR10，原生播放通过。 |
| V04 | 4K60 PQ 对照原生播放通过。测试窗口里只确认 PQ，保留「PQ (ST 2084)」标签。 |
| V05 | HLG 标签和原生播放通过。 |
| V06 | 界面显示原生播放器无法播放视频轨道，信息面板仍报 HDR10+。相同压缩样本的 `hev1`／`hvc1` 内存对照见 [专项报告](../Docs/Performance.md)。 |
| V07 | AVC BT.709 普通视频，信息面板报 SDR。 |
| V08 | DJI 8K 由球面视频 UUID 自动识别。实测同一 AVPlayerItem 输出 7680 × 3840 原始 10 位尺寸，Metal 投影并复用进度、暂停与定位。 |
| P01 / P02 | 合成 2:1 JPEG 与含 GPano 的同尺寸 JPEG，分别验证平面／自动全景。合成经纬线图在 UI 中验证投影与视角菜单。 |

亮度、色彩差异、帧呈现和适用边界见 [中文专项报告](../Docs/Performance.md)。

## 初版历史基线

2026-12-08 在 MacBook Air M4、macOS 27.2.1、Xcode 27.2 上，用应用源码与初始提交 `fe068f5` 一致的 Release 包验收。扫描外置盘素材目录中的 16 个原文件，另临时提取两套实况的 4 个成员，生成 1 个双页 TIFF。原文件仅用于本机读取。清单和 SHA-256 保存在被 Git 忽略的 `.build/media-compatibility/`。

**当前验收目标是 SDR 显示下的色彩还原。** 内屏在采样时的当前 EDR 余量为 1.0，系统报告的潜在值为 2.0。用户现场反馈测试期间 HDR 来源视频的显示效果可接受。本轮记录基础播放、文件信号和这一主观观察。色彩准确度、逐场景 HDR 映射、动态元数据的实际应用、掉帧率和音画同步仍需各自验证。

## 素材矩阵

“播放通过”指打开、进度推进、暂停和进度定位。短实况成员重点检查起播。图片基本检查涵盖选中、显示尺寸和缩放。旋转视频的尺寸按编码 → 显示顺序记录。视频和 TIFF 的位深指每分量位深。GIF 使用索引色，ImageIO 的 8 bit 是解码后的通道位深。

| ID 与文件 | 格式与关键元数据 | 预期 | 实测与问题 | 后续状态 |
| --- | --- | --- | --- | --- |
| I01 `IMG_7188.jpg` | JPEG，6240 × 4160，8 bit，Display P3，Canon EOS RP | 正确显示、缩放及读取 EXIF | 显示与缩放通过。机身、EF70-200mm f/4L IS USM、ISO 800、1/250 s、ƒ/8、200 mm 均与 ExifTool 一致 | 保留回归 |
| I02 `IMG_20261208_085331.heic` | Huawei Mate 70 Pro+ 静态 HEIC，3072 × 4096，8 bit 基图，P3 色域／sRGB EOTF，`tmap` | 显示静态和 SDR 色彩，记录增益图 | 显示与缩放通过。应用同配置预览为 8 bit、headroom 1，系统专门请求 HDR 可得 10 bit、headroom 4.43。用户确认它是静态，未发现独立视频容器或电影轨道 | 保留 SDR 基线，HDR 输出另测 |
| I03 `2026-04-11 160452.livp` | ZIP，含 HEIC 静态与 MOV 动态成员，成员的内容标识符相同 | 一套实况只占一个浏览项，可在原画布触发播放 | 初版同层列表排除 LIVP，强制发送打开事件也未切换到该文件。拆分只用于诊断 | 下一阶段实现统一实况项 |
| I03a 实况内 `2026-04-11 160452.jpg` | 后缀 JPG，真实/解码格式 HEIC，4032 × 3024 → 3024 × 4032，Display P3；8 bit 基图和增益图 | 单独可解码，成品作为实况静态画面 | 显示、朝向、缩放通过。面板分别显示系统类型 JPEG、实际格式 HEIF；同配置预览 headroom 1，显式 HDR 解码为 10 bit、headroom 4.95 | 合并至 I03 |
| I03b 实况内 `2026-04-11 160452.mp4` | 扩展名 MP4，`qt` 品牌，HEVC `hvc1` 8 bit，1920 × 1440 → 1308 × 1744，23 fps、约 1.98 s，P3-D65／709 传递，LPCM | 可起播，成品只在实况画布内播放 | 拆出的成员经初版起播并显示进度。静态成员的 HDR 增益图与视频轨的色彩标记分开记录 | 合并至 I03 |
| I04 `IMG_20261204_085629.livp` | 华为 ZIP，含同名主干的 HEIC 和 MP4。本次未读到 iPhone 式共享内容标识符 | 一套实况只占一个浏览项，可在原画布触发播放 | 向初版发送原包打开事件，窗口未切换到该文件。两个成员可独立解码 | 与 I03 一并验证统一实况交互 |
| I04a 实况内 `IMG_20261204_085629.jpg` | 后缀 JPG，真实格式 HEIC，3072 × 4096，8 bit 基图，P3 色域／sRGB EOTF，增益图 HDR | 可显示并缩放，作为 I04 的默认静态画面 | 初版显示和缩放通过。默认预览 headroom 1，独立显式 HDR 解码得 10 bit、headroom 4.43 | 合并至 I04，保持 SDR 映射 |
| I04b 实况内 `IMG_20261204_085629.mp4` | MP4，HEVC `hvc1` 8 bit，1920 × 1440 → 1440 × 1920，28.85 fps、3.12 s，P3-D65／sRGB，AAC 单声道 | 可起播，成品只在实况画布内播放 | 初版可起播，再切回静态图。图片的增益图 HDR 与此视频成员的 SDR 色彩标记分开记录 | 合并至 I04 |
| G01 `鲸鱼娘DeepSeek砸锅要走你的token.gif` | GIF89a，420 × 511，9 帧／0.38 s，sRGB，循环 0 | 显示、缩放、无限循环 | 界面通过，逐帧回归验证首帧在末帧后重现 | 保留回归 |
| G02 `弄一车肥鱼来弄你.gif` | GIF89a，240 × 426，48 帧／4.8 s，sRGB，循环 0，有透明帧 | 动画循环及透明像素 | 界面通过，回归确认循环和解码后的 alpha 通道 | 保留回归，到像素级的合成准确度待测 |
| G03 `砸锅卖铁索要token.gif` | GIF89a，320 × 426，14 帧／1.4 s，sRGB，循环 0 | 显示、缩放、无限循环 | 界面和逐帧循环通过 | 保留回归 |
| G04 `若不是你突然闯进我生活.gif` | GIF89a，480 × 270，140 帧／7 s，sRGB，循环 0 | 显示、缩放、无限循环 | 界面和逐帧循环通过 | 保留回归 |
| G05 合成无循环扩展 GIF | 2 帧，0.12 s + 0.34 s | 播一轮后停止 | 原测试稳定失败。无循环扩展的文件被 ImageIO 报为循环计数 1，当前代码返回了第三帧 | 待修，保留失败断言 |
| G06 合成显式无限循环 GIF | 2 帧，NETSCAPE 循环字段 0 | 第一轮结束后继续 | 新增测试通过 | 保留回归 |
| T01 合成 `compat-16bit-alpha-2page.tiff` | Display P3，双页 640 × 400 / 340 × 600，16 bit、alpha | 首图能看，准确报告位深与页数 | 初版显示首图，可缩放，面板报 2 页和 16 bit。独立探针确认预览 16 bit 并保留 alpha。无第二页浏览入口 | 首图回归已覆盖，多页浏览待需求 |
| R01 真实 RAW／相机 TIFF | 本次素材目录未见对应原片 | 以具体机型和压缩方式验收 | TIFF 仅有合成基线。RAW 未验证 | 待补真实素材 |
| V01 `VID_20261208_080948.mp4` | MP4，HEVC Main 10 `hvc1`，3840 × 2160 → 2160 × 3840，29.97 fps，BT.2020／HLG，AAC 立体声 | 正常 SDR 播放并正确识别 HDR Vivid | 基础播放通过。120 个压缩样本中 119 个检出 CUVA v1 动态 SEI；面板只标 HLG | 优先补独立格式识别，动态映射待专项 |
| V02 `2025-10-31 154942.mov` | MOV，HEVC Main 10 `hvc1`，3840 × 2160 → 2160 × 3840，59.97 fps，BT.2020／HLG，`dvvC`，Dolby Vision Profile 8.4 | 可在 SDR 屏播放并标记 Dolby Vision | 基础播放和标签通过。抽到 119/120 个含 NAL 62 的压缩样本 | 保留回归，专项色彩与逐帧处理待测 |
| V03 `test_pq.mp4` | MP4，HEVC Main 10 `hvc1`，1920 × 1080、30 fps，BT.2020／PQ；含母版和内容亮度 SEI | 播放，正确识别 PQ 来源 | 基础播放通过，面板标 PQ (ST 2084) | 保留回归；[公开样片来源](https://github.com/andrewhsugithub/hdr-sdr-converter/blob/main/test_pq.mp4) |
| V04 `iPhone11_4K-recorder_59.940HDR10.mov` | MOV，HEVC Main 10 `hvc1`，3840 × 2160、约 59.91 fps，BT.2020／PQ，LPCM | 播放 4K60 级 PQ MOV，区分普通 iPhone Dolby Vision | 基础播放通过，面板标 PQ。首批 120 个样本未见静态 HDR SEI 或动态 HDR 信号，记录为用户提供的 HDR10 样本／实测 PQ | 保留回归，完整信号及持续帧率待测 |
| V05 `test_hlg.mp4` | MP4，HEVC Main 10 `hvc1`，1920 × 1080、29.97 fps，BT.2020／HLG | 播放并识别 HLG | 基础播放及标签通过，首批样本没有 Vivid SEI | 保留为 Vivid 的 HLG 对照 |
| V06 `hdr10+test_lake_2021_02_01.mp4` | MP4，HEVC Main 10 `hev1`，3840 × 2160、约 59.98 fps、59.84 s，BT.2020／PQ，AAC | 作为 HDR10+ 动态映射的候选对照 | 初版拒播并标 PQ。抽样 118/120 检出 ST 2094-40。AVAsset 和视频轨均报不可播，缩略图生成失败。QuickTime 和跳过前置检查的独立播放器可推进时间轴，画面解码与动态显示仍未证实 | 适配暂缓 |
| V07 `原来是鲸小子啊.mp4` | MP4，AVC High `avc1`，8 bit，480 × 852、30 fps，BT.709 SDR | 普通 SDR 视频播放 | 基础播放通过，无 HDR 标记 | 普通视频对照 |
| V08 `25.12.29收菜_全景_injected.mp4` | MP4，HEVC Main 10 `hvc1`，7680 × 3840、25 fps，BT.709 SDR，XMP 经纬投影，约 6.2 GB | 平面播放基本可用，保留全景信息供后续 | 初版可平面起播、暂停及定位。当前无球面投影和交互，未跑完 14 分钟 | 全景适配暂缓 |

## HDR Vivid 与 SDR 色彩

使用 AVAssetReader 的压缩输出读取 HEVC SEI，在 T.35 用户数据中验证中国国家码 `0x26`、CUVA 提供者代码 `0x0004` 和 Vivid v1 代码 `0x0005`。看到 Vivid 扩展的文件也有 BT.2020/HLG 基础轨。Apple 对该样片公开的 Core Media 原子没有列出 `cuvv`，因此识别需要允许通过真实码流信号建立证据。应用的当前代码只从已知 Dolby Vision 信号与传递函数生成摘要，于是显示 HLG。文件存在动态元数据、系统是否实际采用该元数据、LCD 上的色彩观感分别记账。 [UWA 封装指南](https://www.uhd-world-association.com/wp-content/uploads/2024/10/UWA-6-TUWA-005.2-1-2022-HDR-Video-Technology-Part-2-1-Application-Guide-to-System-Integration.pdf) · [FFmpeg T.35 解析](https://www.ffmpeg.org/doxygen/trunk/itut35_8c_source.html)

近期保持 AVPlayerLayer 的系统播放路径，以华为 Vivid、纯 HLG、PQ 和 709 SDR 为四组。下一轮色彩验收在同一显示模式和亮度下暂停于相同时间点，对照 QuickTime，检查肤色、暗部、饱和色和高光过渡。若要验证 CUVA 动态映射，需同一码流有／无 CUVA 动态数据的对照，结合可信参考渲染和预先选定时间点。普通截图与播放器当前状态不足以认定动态映射已经应用。 [Apple HDR 播放技术说明](https://developer.apple.com/documentation/technotes/tn3145-hdr-video-metadata)

## 技术路线与优先级

1. **优先修复 GIF 结束行为。** 区分无循环扩展、明确无限循环和有限重复。现有 ImageIO 仍可解码各帧，主要代价是小型元数据读取和增加边界测试。
2. **优先实现一个实况项。** iPhone LIVP 用 ZIP 成员和匹配的内容标识符配对，并验证视频轨和静态锚点。华为样片按同一包内唯一且主干相同的已验证图片、视频成员配对。在原画布显示静态图，点「实况」播放一轮，按住空格开始播放、松开恢复静态，切换文件立即停播。macOS 26+ 使用原生 Liquid Glass 按钮样式，macOS 14/15 用同一交互的系统按钮样式。PhotosUI 对 macOS 的 Live Photo 对象有使用场景约束，先验证文件级公开接口，通用后备采用 AVPlayer，复用原播放生命周期。ZIP 成员只在当次打开期间临时读取，限制解包的文件类型、数量和大小。 [Apple PHLivePhotoView](https://developer.apple.com/documentation/PhotosUI/PHLivePhotoView?changes=l_2&language=objc) · [原生 Liquid Glass 按钮](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass)
3. **补 Vivid 识别并做 SDR 颜色基线。** 只读解析首批压缩样本，识别成本远低于逐帧软件解码。MediaInfoLib 可作为 BSD-2-Clause 的识别参考，FFmpeg 可交叉核验 CUVA。FFmpeg 通常使用 LGPL，启用部分组件会改变整个构建的许可条件。若之后需要完整自定义 SDR 映射，可评估 VideoToolbox 获取 10 bit 像素缓冲区，再以 Metal 实现映射。难点是按帧关联元数据、色域映射、跨屏和能耗。libplacebo 的 LGPL-2.1 渲染和 HDR10+ 色调映射可作比较，其文档未列出 CUVA 映射接口。对 4K60 而言，尽量避免 CPU 解码和跨 CPU/GPU 拷贝。 [MediaInfoLib 许可](https://github.com/MediaArea/MediaInfoLib/blob/master/LICENSE) · [FFmpeg 许可](https://ffmpeg.org/legal.html) · [libplacebo](https://github.com/haasn/libplacebo) · [色调映射输入选项](https://libplacebo.org/options/#tone_map_metadataanynonehdr10hdr10pluscie_y)
4. **保持 HEIC、TIFF、RAW 的原生优先。** HEIC 先用 ImageIO 显式增益图解码和 Core Graphics 的动态范围 API，避免每张照片全尺寸解码。只有系统无法读取所需的 HEIF 辅图时，再考虑 LGPL 的 libheif 及其编解码插件许可。TIFF 先加按页读取、缓存一页的原生实现，特殊压缩或分块需求再评估宽松许可的 LibTIFF。RAW 先用 ImageIO／CIRAWFilter 按真实机型验证，缺口再评估 LGPL 2.1／CDDL 1.0 双授权的 LibRaw，成本集中在去马赛克、相机配置和大内存。 [Apple HDR 图片渲染](https://developer.apple.com/documentation/coregraphics/adopting-advancements-in-hdr-image-rendering) · [libheif](https://github.com/strukturag/libheif) · [LibTIFF](https://libtiff.gitlab.io/libtiff/) · [LibRaw](https://github.com/LibRaw/LibRaw#licensing)
5. **暂缓 HDR10+ 和 360°。** HDR10+ 有需求时先试只读诊断下的无重编码重封装，并保持色彩标签与动态 SEI，再验证真实视频输出。单个 `hev1` 样片的失败不足以把限制归因给整个 HDR10+ 格式或指定 FourCC。360° 先保留系统平面播放，后续路线沿用现有播放器时钟，以 Metal 渲染经纬投影，并单独验证 8K 性能与动态范围。

本阶段的参考工具只用于验收。应用目标未加入任何第三方运行依赖。

## 重跑与记录

默认测试包含合成透明 16 位 TIFF 和显式无限循环 GIF。设定外置盘路径后，再自动回归佳能 EXIF、华为静态 HEIC、四个真实 GIF 的逐帧与循环、两套 LIVP 各自的图片及视频海报解码，以及五个可播 HDR 来源文件的播放器就绪和资源解绑。旧的无循环 GIF 断言保留。真实文件缺失会报告失败，未设置目录时跳过依赖该目录的四项测试。显示、液态玻璃控件、SDR 色彩观感和帧率仍用界面与专项测量验收。

本轮连接外置盘时，新增 6 项全部通过。完整套件共 18 项，17 通过，唯一失败为 G05。

```sh
xcrun swift test
LUMAVIEW_COMPATIBILITY_MEDIA_DIR="/path/to/media-fixtures" xcrun swift test --filter CompatibilityTests
mkdir -p .build/media-compatibility
xcrun swift Scripts/media-inventory.swift "/path/to/media-fixtures/"* > .build/media-compatibility/native.json
shasum -a 256 "/path/to/media-fixtures/"* > .build/media-compatibility/sha256.txt
```

本轮使用 ExifTool 13.59、本机 `file`／`sips`、ImageIO 和 AVFoundation。ExifTool 和 SHA-256 的本地导出可对照 `.build/media-compatibility/exif.json` 和 `.build/media-compatibility/sha256.txt`。码流抽样上限为每 HEVC 轨起始 120 个样本，未命中表示该窗口未发现。每次更改解码、信息面板或播放代码后，运行上面的对应检查，为改动涉及的矩阵项补记构建提交、系统、显示模式、文件哈希、预期值、实际结果及修复状态。原片留在外置盘。派生媒体只用于当次临时检查，结束后清理。仓库只保存测试逻辑和基线记录。

## 静态 SVG 实机复测 · 2026-12-21

使用 Xcode 27.3 构建的 arm64 Release 包，通过系统打开事件读取外置盘原图，再按方向键切换。三张图的宽度均为 180 mm。AppKit 负责静态绘制，画布按现有分级解码预算请求更高分辨率。

| 文件 | viewBox | 窗口检查 |
| --- | --- | --- |
| Fig2_Annotation.svg | 0 0 1200 1148 | 分支路径、分类图例、下方四个模型可见 |
| Fig4_Segmentation.svg | 0 0 1500 1310 | 三组箱线图、散点、坐标轴与标签可见 |
| Fig5_Structure.svg | 0 0 1200 705 | 表格、置信区间、β 下标可见，详情显示 180mm × 105.75mm 和 viewBox |

损坏 SVG 显示「无法读取图片」，可以继续切换至 PNG、无声 MOV 和 PNG。未做逐像素对照，未验证外部资源、动画或交互。
