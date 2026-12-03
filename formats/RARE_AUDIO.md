# 稀有音频格式实现与验收（2026-12-04）

本轮完成播放器、扫描预设、智能列表及错误提示的软件补齐。使用九个原创音频文件、
一个 Kodi XSP 和一个 CDA 描述文件；不下载商业音乐，不绕过 DRM。
生成器、CC0 声明、固定工具版本及 SHA-256 在 `test-materials/playback/rare-audio-manifest.json`。
macOS 与 iPhone 17 Pro / iOS 26.5 模拟器各 10 个原生播放场景最终全部通过。
实际 `RoutedPlayerBackend` 结果及音频统计见 [rare-audio-results.json](rare-audio-results.json)。
改动尚未提交/发布，以下为注明变体和平台的验证，不等于全平台/全部变体支持。

| Linear | 范围 | macOS 实际播放 | iOS 26.5 模拟器 | 限制 |
|---|---|---|---|---|
| ALL-342 | RIFF DSMF / DSIK v2 | 通过 | 通过 | 不代表所有同名 DSM 格式 |
| ALL-274 | 未加密 CRI AAX、未加密 AAX 品牌 AAC/MP4 | 两种通过 | 通过 | 后者为原创合成文件，非 Audible 服务下载；加密文件明确提示不支持 |
| ALL-336 | PSID v2 / PAL / 6581 | 通过，约 440 Hz | 通过 | VLC sidplay2/reSID；无固有时长，不伪造 Seek/结尾预期 |
| ALL-354 | APlayer UNIMod 1.06 | 通过 | 通过 | 新增 FFmpeg libmikmod demuxer；输入最多 32 MiB，渲染最多 30 分钟 |
| ALL-343 | Nintendo DSP / GC-ADPCM | 通过 | 通过 | 本地文件；单/双声道、零初始历史状态 |
| ALL-364 | HALPST HPS / GC-ADPCM | 通过 | 通过 | 本地文件；循环块只遍历一轮；零初始历史状态 |
| ALL-356 | Yuke's YMF 音频 / 双声道 GC-ADPCM | 通过 | 通过 | 本地音频变体，非视频 YMF |
| ALL-368 | NICE NMF 单流 G.711 | 通过 | 通过 | 本地 A-law/µ-law，原创 µ-law 实测；多路通话/其他编码明确拒绝 |
| ALL-355 | 本地 Kodi songs 智能列表 | 库查询至队列实际播放通过 | 通过 | 显式规则子集，见下文 |
| ALL-361 | Windows CDA → 原盘 CDDA | 软件测试通过 | 不适用 | 按用户决定保留真实光驱/音频 CD 验收，任务待验收 |
| ALL-339 | `.adplug` 独立格式 | 不适用 | 不适用 | 用户确认按 Canceled 关闭，保留上游依据 |

音频通过项验证起播、解码音轨及非静音；有限时长项还验证 Seek 后继续播放和到达结尾。
DSP/HPS/YMF 使用 Dart 有界读取并封装原始压缩帧为 GENH，由现有 FFmpeg ADPCM_THP 解码；
NMF 保留压缩 G.711 字节，封装 WAV 后交给同一内核。临时文件随切换/释放清理。
不新增播放内核。SID 直接路由 VLC，避免先失败再回退时对早期状态的误判。
UNI 使用 libmikmod 的独立临时 PCM 文件，原生全局混音器串行渲染，之后播放/Seek 各自独立。

已将 SID/DSM/UNI/DSP/HPS/YMF/NMF/AAX 加入默认音频扫描与选择器；XSP/CDA 保持引用语义。
Android、tvOS、Linux、Windows 新用例保持 `unverified`，没有从 Apple 测试推定其他平台通过。
统一素材基线现在 414 项；XSP 的 App 媒体库场景另行记录，不伪装成可直接解码的音频用例。

## XSP、CDA 和 DRM

XSP 支持 `songs`，字段 filename/title/path；is/isnot/contains/doesnotcontain/startswith/endswith；
all/one、title/filename 排序及 limit。只查询可见库并用现有 PlaybackLauncher 解析授权资源，
再生成持有资源生命周期的 M3U；不支持的规则拒绝，不静默忽略。限 XML 64 KiB、规则 32 条、
库扫描 20000 条、结果 200 条，禁用 DTD/实体，仅允许解析后的 file/http/https URI。
真实 PlayerController.openLocal → LibraryService SQL → original.xsp + original.dsm 生成的队列已通过原生播放，约 441 Hz / RMS 0.138。
不宣称完整 Kodi 数据模型或远程 XSP 导入。

CDA 校验 44 字节 RIFF/CDDA，Windows GetDriveTypeW 确认光驱根目录后，通过 `cdda://`、
`:cd-audio` 和 `:cdda-track` 读取对应原盘音轨。普通目录中的复制品、UNC、非光驱、非 Windows
明确提示需要原盘。解析、路由与无效引用软件测试通过。真实曲目/音频/Seek/结尾/拔盘尚待设备验收，
用户已确认“先完成软件部分并保留设备验收”；合成 CDA 描述文件不算真实设备证据。

AAX 明确区分 CRI 和 ISO BMFF。合成 clear AAX 品牌文件能验证无加密 AAC 容器路径，
不代表已验证 Audible 服务交付的文件。解析加密原子 adrm/enca/tenc、AAXC 品牌并提示限制；
只读取容器结构，跳过 mdat，避免对普通音频数据误判。不实现激活、密钥提取或 DRM 绕过。

AdPlug 上游明确它是播放库，支持 RAW/IMF/CMF 等具体格式，没有把 `.adplug` 定义为独立格式。
按用户决定关闭 ALL-339，不生成虚构样本，也不扩大扫描白名单。

Apple 构建同时修复中断配置缓存：以成功生成的 config.status 判断配置是否有效，避免
中断留下 config.log 后复用旧配置、漏装 SID。最终框架逐架构检查 SID 模块及共享 FFmpeg，
不再只凭构建成功判断功能存在。FFmpeg 缓存识别共享库；明确使用已检查 SDK 的模式下，
其 Apple hook 与 VLC/libmpv 一致验证预置产物，避免测试中再次重建依赖。

## 参考解码与复现

DSP/HPS 由固定 MIT 许可 VGAudio 源码从原创 440 Hz WAV 编码并独立回读，6 秒、RMS 约 0.17263。
YMF 被独立 vgmstream-cli 读取为 6 秒双声道、RMS 0.17263。
NMF 用上游 chunks_generator 提取原始 G.711 再独立解码，6 秒、RMS 0.08864。
UNI 用独立 libmikmod 解码为约 3.901 秒、RMS 0.13757；曾发现并修正生成器乐器数量导致的静音。
素材缓存同时修复为按 SHA-256 更新，避免等长文件替换后继续测试旧字节。

```sh
# test-materials 中：基础原创文件（需要 Python/FFmpeg）
python3 playback/build_rare_audio.py
# 构建 DSP/HPS/YMF 所需固定上游工具
# VGAudio checkout: 9d8f6ea04c83cccccb3dd7851a631bbd53a8dbbe
python3 playback/build_rare_audio.py --vgaudio-source /path/to/VGAudio

# package-media 中：实际 App 后端播放
OPX_PARALLEL=1 tool/test_formats.sh --engine auto --pack \
  --only 'pack-all-274-aax,pack-all-274-aax-clear,pack-all-336-sid,pack-all-342-dsm,pack-all-343-dsp,pack-all-354-uni,pack-all-356-ymf,pack-all-364-hps,pack-all-368-nmf'
# iOS：追加 --device <已启动模拟器 UUID>

# openplayx 中：真实库 SQL 生成 XSP 队列，供原生 formats_test.dart 的 OPX_SAMPLES 引用
OPX_XSP_REPORT=/tmp/opx-xsp-native flutter test test/capabilities/smart_playlist_native_fixture_test.dart
```

## 格式依据

- [DSIK DSM](https://github.com/OpenMPT/openmpt/blob/master/soundlib/Load_dsm.cpp)
- [UNIMod](https://github.com/sezero/mikmod/blob/master/libmikmod/loaders/load_uni.c)
- [CRI AAX](https://github.com/FFmpeg/FFmpeg/blob/master/libavformat/aaxdec.c)
- [VGAudio DSP/HPS](https://github.com/Thealexbarney/VGAudio)
- [Yuke YMF 音频结构](https://github.com/vgmstream/vgmstream/blob/master/src/meta/ymf.c)
- [Kodi Smart playlists](https://kodi.wiki/view/Smart_playlists)
- [NICE NMF](https://github.com/quarckster/nmf_to_wav)
- [VLC SID 模块](https://github.com/videolan/vlc/blob/3.0.x/modules/demux/sid.cpp)
- [VLC CDDA 参数与读取](https://github.com/videolan/vlc/blob/3.0.x/modules/access/cdda.c)
- [AdPlug 是库的上游说明](https://adplug.github.io/download.html)、[支持的具体格式](https://adplug.github.io/)
