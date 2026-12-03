# Pixel 9 Android HDR 真机验证（2026-12-03）

结论：7/7 素材均能起播并取得画面，使用 MediaCodec 硬解；本次默认路由未触发真实 HDR，系统输出仍为 SDR。

## 环境与版本

- Pixel 9（tokay），Android 17，内置屏；USB ADB 传输素材，不投屏。
- 独立测试包 `com.openplayx.hdr_audit`，当前工作区 Debug integration host，非正式发布 App。
- mpv：`mpv v0.42.0-UNKNOWN`；安装 APK SHA-256：`531b500da51bad20c0c4531b07722298fbc6f5b3b49a2aa0d8c9fccf707c5e6c`。
- 已核对设备实际安装 APK hash 与构建文件一致；pubspec.lock、原生组件 hash 与各仓库 commit/dirty 状态随原始报告保存。
- SurfaceFlinger 报告 HWC `hdr10plus=true hdr10=true hlg=true dv=false`；能力声明不代表本次播放已触发 HDR。

## 实测结果

| 素材 | 起播/画面 | 硬解 | 输入 transfer → 渲染目标 | 输出丢帧 / 解码丢帧 | 实际显示 |
|---|---|---|---|---|---|
| dv-p5 | 通过 | mediacodec | bt.1886 → bt.1886 | 3 / 0 | sRGB / SDR |
| dv-p8.1 | 通过 | mediacodec | pq → gamma2.2 | 1 / 0 | sRGB / SDR |
| dv-p8.4 | 通过 | mediacodec | hlg → gamma2.2 | 3 / 0 | sRGB / SDR |
| hdr10 | 通过 | mediacodec | pq → gamma2.2 | 0 / 0 | sRGB / SDR |
| hdr10plus-pq | 通过 | mediacodec | pq → gamma2.2 | 0 / 0 | sRGB / SDR |
| hdr10plus | 通过 | mediacodec | bt.1886 → bt.1886 | 0 / 0 | sRGB / SDR |
| sdr-control | 通过 | mediacodec | bt.1886 → bt.1886 | 0 / 0 | sRGB / SDR |

原始 hdr10plus 是缺 PQ 标记的负向对照；hdr10plus-pq 是同一片源仅修复 HEVC 色彩标记的副本，未重新编码。首秒 ffprobe 仍包含 SMPTE2094-40 动态元数据；完整原片/新片 hash、生成命令与 probe 均保存。元数据存在不证明动态映射生效。

各片在播放开始后留出约 8 秒采集窗口；3 秒和 6 秒合成短片在窗口结束前已播完，因此这不是持续播放或高码率性能验收。丢帧为该次短观察的累计计数，不作长播性能通过结论。

## HDR 与 SDR 判定

各片的显示抓取均为 `Current color mode: ColorMode::SRGB (7)`，应用 SurfaceView 的 dataspace 为 `V0_SRGB`，HDR layer event 计数为 0。HDR10、补正 HDR10+、DV P8.1/P8.4 的 mpv 渲染目标为 BT.709 / gamma2.2。结合两层证据，本次配置没有真实 HDR 输出。不能把输入 PQ、纹理中间格式 rgba16f 或 MediaCodec 硬解当作面板 HDR。

DV P5 的硬解返回 BT.709 / BT.1886；P8.1/P8.4 起播不能证明完整 Dolby Vision/RPU 映射。该设备 HWC 原生 DV 支持为 false，三个 profile 的完整 DV 输出不计通过。

用户只确认“基本画面正常，未见黑屏或明显异常”，并明确无法判断色差与亮度增强；因此色彩准确度、参考白/高光亮度、HDR10+ 动态映射、准确 SDR 回退、光学测量和持续性能全部保留未验证。没有要求用户通过肉眼证明这些项目。

## 复现与证据

从 package-media 运行：

```sh
python3 tool/hdr_android_audit.py --device <ADB设备ID> --run build/hdr-android-<新运行名>
```

本次原始目录：`build/hdr-android-pixel9-all28-20261203/`，包含 source-identities.json、execution.json、android-summary.json、acceptance.json、pubspec.lock、native-components.json、flutter.log、app-logcat.txt、各片 display/SurfaceFlinger 抓取、系统截图和 runtime JSON/renderer 截图。

`acceptance.json` 已填入 Android 的已观察项目；HDR 输出记录为本配置不支持，色彩/亮度与 SDR 正确性保留未验证，其余平台不沿用本次结论。补正 HDR10+ 作为独立派生片保存证据，未替换原 catalog hash。ALL-28 仍未整体验收完成。
