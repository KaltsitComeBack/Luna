# Luna 视频兼容性实测

2026-12-09，MacBook Air M4、24 GB、macOS 27.2.1、Xcode 27.2。修改前为 `d84e206`，修复版使用相同机器及外接 SSD。FFmpeg / ffprobe 9.1 用于素材生成与核对，备用播放运行时为 VideoLAN 官方 VLC 3.0.24 arm64。

## 原片与大写扩展名

两份 AVI 的 SHA-256 完全相同，两份小写 FLV 的 SHA-256 也完全相同。大写 `.FLV` 是小写原片的逐字节副本。两份 MP4 的主品牌都是 `isom`，视频轨分别为 `avc1` 和 `hev1`。表中短横线表示容器没有 `ftyp` 主品牌。

| 样片 | 容器 / 主品牌 | 视频 / 音频 | 分辨率、帧率、时长 | 修复前 | 修复后播放引擎 | 视频硬解证据 |
| --- | --- | --- | --- | --- | --- | --- |
| `sample-10s-640x360 (1).avi` | AVI / — | MPEG-4 Part 2 `xvid` / MP3 | 640×360，30 fps，10.033 s | A | VLC，通过 | 软件 |
| `sample-10s-640x360.avi` | AVI / — | MPEG-4 Part 2 `xvid` / MP3 | 640×360，30 fps，10.033 s | A | VLC，通过 | 软件 |
| `sample-10s-640x360 (1).flv` | FLV / — | FLV1 / MP3 | 640×360，30 fps，10.025 s | A | VLC，通过 | 软件 |
| `sample-10s-640x360.flv` | FLV / — | FLV1 / MP3 | 640×360，30 fps，10.025 s | A | VLC，通过 | 软件 |
| `sample-10s-640x360.wmv` | ASF / — | WMV2 / WMA2 | 640×360，30 fps，10.092 s | A | VLC，通过 | 软件 |
| `sample-h264.mp4` | MP4 / isom | H.264 `avc1` / AAC | 1280×720，30 fps，30.000 s | C | AVPlayer，通过 | 本机支持，AVPlayer 实际未测 |
| `sample-h265.mp4` | MP4 / isom | HEVC `hev1` / AAC | 1280×720，30 fps，30.000 s | B | VLC，通过 | 日志确认使用 VideoToolbox |
| `sample-uppercase.FLV` | FLV / — | FLV1 / MP3 | 640×360，30 fps，10.025 s | A | VLC，通过 | 软件 |

## 补充样片

生成的画面为移动测试图，白色块每秒闪一次，同期加入 880 Hz 测试音。WMV3 和 VC-1 来自 FFmpeg 公共测试库，保留压缩视频轨并截取约 10 秒。VC-1 源无音轨，测试副本加入 WMA2 测试音，画面保持原码流。修改前的 VC-1 基线使用同一视频轨的无声版。 [WMV3 来源](https://samples.ffmpeg.org/archive/all/asf+wmv3+wmav2++WMV9Drifting.asf) · [VC-1 来源](https://samples.ffmpeg.org/V-codecs/WVC1/Test_1440x576_WVC1_6Mbps.wmv)

| 样片 | 容器 / 主品牌 | 视频 / 音频 | 分辨率、帧率、时长 | 修复前 | 修复后播放引擎 | 视频硬解证据 |
| --- | --- | --- | --- | --- | --- | --- |
| `asf-wmv1-wma2.wmv` | ASF / — | WMV1 / WMA2 | 640×360，30 fps，10.086 s | A | VLC，通过 | 软件 |
| `asf-wmv2-wma2.wmv` | ASF / — | WMV2 / WMA2 | 640×360，30 fps，10.086 s | A | VLC，通过 | 软件 |
| `public-wmv3.wmv` | ASF / — | WMV3 Simple / WMA2 | 448×336，30000/1001 fps，11.601 s | A | VLC，通过 | 软件 |
| `public-vc1.wmv` | ASF / — | VC-1 Advanced `WVC1` / WMA2 | 1440×576，25 fps，10.043 s | A | VLC，通过 | 软件 |
| `flv-flv1-mp3.flv` | FLV / — | FLV1 / MP3 | 640×360，30 fps，10.025 s | A | VLC，通过 | 软件 |
| `flv-h264-aac.flv` | FLV / — | H.264 / AAC | 640×360，30 fps，10.067 s | A | VLC，通过 | 日志确认使用 VideoToolbox |
| `avi-mpeg4-mp3.avi` | AVI / — | MPEG-4 Part 2 `FMP4` / MP3 | 640×360，30 fps，10.033 s | A | VLC，通过 | 软件 |
| `avi-mjpeg-pcm.avi` | AVI / — | MJPEG `MJPG` / PCM S16LE | 640×360，30 fps，10.000 s | C | AVPlayer，通过 | 本机支持 JPEG，AVI 实际未测 |
| `avi-h264-pcm.avi` | AVI / — | H.264 `H264` / PCM S16LE | 640×360，30 fps，10.000 s | B | VLC，通过 | 日志确认使用 VideoToolbox |
| `isom-avc1-aac.mp4` | MP4 / isom | H.264 `avc1` / AAC | 640×360，30 fps，10.000 s | C | AVPlayer，通过 | 本机支持，AVPlayer 实际未测 |
| `isom-hvc1-aac.mp4` | MP4 / isom | HEVC `hvc1` / AAC | 640×360，30 fps，10.000 s | C | AVPlayer，通过 | 本机支持，AVPlayer 实际未测 |
| `isom-hev1-aac.mp4` | MP4 / isom | HEVC `hev1` / AAC | 640×360，30 fps，10.000 s | B | VLC，通过 | 日志确认使用 VideoToolbox |
| `isom-mpeg4-aac.mp4` | MP4 / isom | MPEG-4 Part 2 `mp4v` / AAC | 640×360，30 fps，10.000 s | C | AVPlayer，通过 | 本机无 MPEG-4 Part 2 硬解能力 |

## 测试判定

修改前的 Luna 在实测系统上识别并列出了全部 21 个文件。A 类在 AVFoundation 的容器或轨道读取阶段报「无法打开」，没有详情、海报和画面。B 类读得到尺寸、时长和编码，视频轨原生预检拒播，海报也失败。C 类通过海报、详情、实际画面、暂停、定位和恢复检查。修复前的窗口基线未独立测音轨采样与物理输出。

修复后以 Luna 的真实 AppKit 窗口和文件打开回调逐个验证列表及选中项、海报像素、分辨率／时长／编码、实际首帧和进度、暂停、定位、恢复、到达末尾。测试以现有播放会话触发定位，界面鼠标拖拽的检查单独记账。六轮 FLV 与 H.264 快速切换最后都落在指定文件。VLC 在片尾释放播放项，备用画布此时变黑，仍可按空格重播。原生 AVPlayer 到达片尾后保留可重播项，切换与关闭会解绑，符合原行为。备用库会在进程内保持加载，以便再次打开旧视频。

VLC 的 16 个样片都记录到了实际送往音频输出模块的缓冲。AVPlayer 的 5 个样片通过测试用的音频处理 tap 记录到 PCM。WMV3 公共样片在首次取样只有少量音频缓冲，该片的连续听感需要单独验证。缓冲与 PCM 计数可确认音频经过播放链，扬声器听感、音频失真和毫秒级音画同步仍未验证。VLC 的 VideoToolbox 日志确认了选用的解码模块。本机 VideoToolbox 报告支持 H.264、HEVC 和 JPEG 硬解，报告 MPEG-4 Part 2 和 VC-1 无硬解能力。本轮没有从 AVPlayer 获取单文件硬解计数器。

旧容器的详情由 libVLC 原生解封装提供，个别 ASF 文件的标称帧率可能缺失，面板保留容器时长，可能与 ffprobe 的末包时长相差几十毫秒。内部拖动或停止时有个别 LibVLC 解码器日志，受影响样片在矩阵中仍完成后续画面、定位和结束断言。暂无长时掉帧、泄漏仪表、能耗或 4K 备用路径的数据。

## 构建与原有功能回归

SwiftPM 完整回归 29 项通过，含外接盘原有素材的 JPEG、HEIC、GIF、两套 LIVP、HDR 信号、Dolby Vision、DJI 全景原始帧，以及损坏 MOV 错误恢复。ARM64 Release 构建、`codesign --verify --strict` 和应用包文件检查通过。应用包约 5.1 MiB，包含主程序、图标和项目资料。

## 发布包界面验收

通过系统打开事件打开大写 FLV。确认侧栏列出 8 份原片及对照文件，右栏显示 640×360、10.025 s、Flash Video 和 MP3。空格重播并暂停，再将实际滑块从约 0.7 s 拖到 7.724 s，画面内时间码跳至 7.667 s，保持暂停。用方向键切换到 HEVC、原生 H.264 和 AVI。通过文件选择面板打开 WMV，看到首帧和 WMV2／WMA2 详情。通过同一面板打开原有 Display P3 JPEG，画布、EXIF 区和同层缩略图正常显示。鼠标拖拽在大写 FLV 做了界面抽查，其余样片的定位由窗口测试操作播放会话验证。

## CPU 与常驻内存

同机 Release 进程于起播约 2 秒后取 3.5 秒 CPU 时间差，再读当时的进程 RSS。CPU 以单核为 100%。H.264 各三轮取中位数，备用路径各取一轮。表中数据限于 Luna 进程，系统播放服务、功耗和长时内存漂移未纳入。

| 场景 | 修改前 CPU / RSS | 修改后 CPU / RSS |
| --- | --- | --- |
| 仅 H.264 `sample-h264.mp4` | 3.69% / 101.2 MiB | 3.98% / 101.2 MiB |
| 混合目录播放同一 H.264 | 3.97% / 104.3 MiB | 4.24% / 209.1 MiB |
| 混合目录播放 HEVC `hev1` | 无法起播 | 9.91% / 210.0 MiB |
| 混合目录播放大写 FLV | 无法起播 | 9.90% / 219.4 MiB |

仅有原生格式时，短测的常驻内存一致。混合目录为同层旧视频解海报会加载 VLC，进程 RSS 高出约 105 MiB，即使当前选中的是原生播放的 H.264。这个增量包含 VLC、插件、缩略图及其短时解码开销。

## 存放与复跑

外接盘目录 `/Volumes/Lexae NM620/Codex_Backup/LumaView 开发数据/VideoCompatibility` 下保存 `fixtures`、生成脚本、工具、逐文件 ffprobe JSON、SHA-256 和原始日志。首次使用时可提供官方签名的 VLC 3。Luna 会检查 `/Applications/VLC.app` 和 `~/Applications/VLC.app`，也接受 `VLCApplicationPath` 指向外接盘的 VLC 应用包。本机已配置该路径，使用仓库的签名发布包验证。更换 VLC 路径后重启 Luna。拔出包含 VLC 的卷后，可用本机 VLC 或原生播放支持的素材。 [VideoLAN 发布目录](https://download.videolan.org/pub/videolan/vlc/3.0.24/macosx/) · [FFmpeg 测试工具构建来源](https://ffmpeg.martin-riedl.de/)

```sh
test_dir='/Volumes/Lexae NM620/Codex_Backup/LumaView 开发数据/VideoCompatibility'
FFMPEG="$test_dir/tooling/ffmpeg" FFPROBE="$test_dir/tooling/ffprobe" \
  bash Tests/VideoCompatibility/generate.sh "$test_dir" '/Volumes/Lexae NM620/Codex_Backup/素材/新增'
LUMAVIEW_VIDEO_FIXTURES_DIR="$test_dir/fixtures" LUMAVIEW_TEST_VLC_APP="$test_dir/tooling/VLC.app" \
  xcrun swift test --filter VideoFormatTests
```
