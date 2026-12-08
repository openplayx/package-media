# ALL-28：HDR 跨平台播放验收

当前状态：**部分完成，尚未完成真机验收**。本文件与 `hdr-samples.json`、
`tool/hdr_acceptance.py` 是验收入口；素材回归的 `pass` 是播放预期，不是 HDR 输出认证。

2026-12-08 更新：iPhone 14 的 HLG → 原生 Metal EDR 已通过真机播放、暂停、
跳转和关闭测试；Pixel 9 已观察到 RGB10_A2 / BT.2020 PQ 的系统 HDR 图层。
tvOS 原生 P010 PQ、Windows D3D11 独立窗口、Linux Wayland Vulkan 独立窗口已接入，
但不据此宣布所有平台/格式验收完成。详见 [本次记录](HDR_NATIVE_20261208.md)。
旧 Pixel 9 的 SDR 结论仅对应旧纹理实现，不能代表更新后的原生输出。

## 当前证据与缺口

| 项目 | 已有证据 | 尚缺 |
|---|---|---|
| macOS HDR10 | 默认原生 Cocoa EDR 路径，浮点层/输出状态及生命周期集成测试 | HDR 显示器触发、颜色与亮度、最终安装包对应证据 |
| macOS HDR10+ | gpu-next 四组对照证明动态元数据影响映射，解码源校验一致 | 默认路径真机显示验收；合格长片、逐场景效果与性能 |
| macOS DV P5/P8.1/P8.4 | 旧纹理路径各 profile 起播、VideoToolbox 和元数据观察 | 当前默认路径、完整 DV 显示链、颜色/亮度与 SDR 回退逐项验收 |
| iOS / tvOS / Android | 公共素材及平台播放回归入口 | 每个平台主真机、OS/显示设备、每格式 HDR 与 SDR 回退证据 |
| 全平台版本追溯 | 播放器和素材 manifest 已存在 | 已安装 App commit、包 SHA-256、实际后端版本和依赖 manifest 绑定 |

Android 已补一次 Pixel 9 真机观察，详见
[HDR_ANDROID_PIXEL9_20261203.md](HDR_ANDROID_PIXEL9_20261203.md)：七个素材均起播，
默认路由使用 MediaCodec 硬解，但系统显示合成仍为 sRGB/SDR，未触发 HDR。
本次安装 APK hash 已与构建包核对一致。颜色/亮度准确度、长播性能及正式发布 App 仍待验收。

历史证据：`build/hdr-audit-20261202/summary.json` 是旧纹理路径的短时起播观察；
`build/hdr-prototype-20261202/summary.json` 是原型测试。它们不能作为后来默认原生路径
或发布安装包的通过证据。原始报告在忽略的 build 目录，见受版本控制的
[HDR_PROTOTYPE.md](HDR_PROTOTYPE.md) 与 [HDR_PLAYBACK.md](HDR_PLAYBACK.md)。
已有显示设备 LU28R55 的 current/potential EDR headroom 均为 1；未测量面板实际亮度。

2026-12-03 本次补齐验证：5 个固定素材均通过本地 SHA-256 与 ffprobe 预检；
验收模板生成 40 条未验证记录，check 返回 1，符合未验收状态。7 个校验单元测试及
`flutter analyze integration_test/hdr_output_audit_test.dart` 通过。
尝试运行该 macOS 集成测试时构建成功，但启动输出却执行旧 formats 测试入口，报
`OPX_SAMPLES is not set; run tool/test_formats.sh`，并出现 `Failed to foreground app`。
该次运行失败，未计入 HDR 播放或输出通过证据；具体启动/构建缓存原因尚未确认。

## 固定素材与完整矩阵

`hdr-samples.json` 复用 test-materials manifest 中的 SHA-256、来源和许可；
覆盖 HDR10、HDR10+、DV P5/P8.1/P8.4。每个素材 × macOS/iOS/tvOS/Android ×
HDR 输出/SDR 回退，共 40 条记录。不同设备、安装包或连接链路建立新 run，不能覆盖旧证据。

已知素材限制：HDR10 是 3 秒静音合成片，只验证基本链路；HDR10+ 合成片缺 PQ/BT.2020
VUI，保留为负向对照，不能据此判定 HDR10+ 不受支持。目录中的 `qualification_blocker`
阻止把这两条素材直接标为完整支持。完成验收前，应补充合法、可听且具有代表性时长/码率
的固定参考片，或补正 HDR10+ 的 bitstream 并记录原片 hash、命令、新 hash、SEI 保留验证。
更新 catalog 后重新 init，旧报告不可冒充新素材结果。新增文件仍遵守 test-materials/AGENTS.md。

## 准备与复核（package-media 目录）

```sh
python3 tool/hdr_acceptance.py init --run build/hdr-acceptance-<唯一运行名>
python3 tool/hdr_acceptance.py check --run build/hdr-acceptance-<唯一运行名>
python3 -m unittest discover -s tool -p test_hdr_acceptance.py
```

仅访问本地，不下载素材；init 按固定 SHA-256 校验文件并记录 ffprobe 容器、codec/profile、
像素格式/位深、色彩标记及首秒帧元数据。缺文件、hash 错误、缺 ffprobe 都记录为 unavailable。
init 成功只表示模板生成成功；`check` 的退出码 0 表示完整记录且已验证，1 表示仍有未验证项，
2 表示证据或结构错误。生成 `acceptance.json`、`report.md`、供桌面审计使用的
`audit-samples.json`；空执行、漏项、重复项不会被认定完成。

在 `acceptance.json` 中逐条填实际观察，`checks` 分别记录解析、解码、真实 HDR 触发、
色彩/亮度、硬解、性能、截图、SDR 回退；状态仅为 `supported` / `unsupported` / `unverified`。
硬解不支持可以与可正确播放并存，但仍须记录；HDR 场景的 SDR 回退检查可保留未验证，
由独立的 SDR 场景记录完成。结论必须附原因，未测量项保留未验证。

每个已观察项目附 note 与 evidence，例如：

```json
{
  "status": "supported",
  "note": "人工观察、方法、时间点、参考值与实测结果写在证据中",
  "evidence": [{"path": "evidence/display-observation.md", "sha256": "文件的64位SHA-256"}]
}
```

证据复制到本 run 目录内，使用相对路径；check 校验其 SHA-256。context 填 App commit、
dirty 布尔值、最终安装包 hash、依赖 manifest 路径/hash、后端实际版本、OS、主设备、
显示器、连接方式（内屏或线材/转接器/HDMI）、时间、测试者及 physical_device=true。
依赖/安装包清单复用 ALL-62 后续分层报告，素材身份复用 ALL-64 后续素材清单。

真实 HDR 触发证据需要记录系统/显示器实际模式；色彩/亮度要记录参考画面、参考白、
高光及方法/仪器或明确的人眼观察限制。HDR10+ 检查场景元数据效果，DV 按 profile
核对 RPU 使用与显示模式。普通 PNG 或 PQ 输入参数不证明面板真实亮度。
性能记录播放时长、帧率/丢帧、硬解、CPU/内存和温度条件；静音短片不能替代长播及可听验证。
SDR 回退要在 HDR 关闭或 SDR 显示链路上验证画面、亮度/颜色与可听输出，不能只记录 fallback 标志。

## 默认路由运行观察

在 `package-media/example` 中运行（绝对路径指向本次 run）：

```sh
flutter test integration_test/hdr_output_audit_test.dart -d macos \
  --dart-define=OPX_HDR_SAMPLES=/absolute/run/audit-samples.json \
  --dart-define=OPX_HDR_REPORT=/absolute/run/runtime
```

审计使用默认 RoutedPlayerBackend，记录输出 renderer、source、headroom、EDR 就绪、
HDR 状态和回退原因，结束时等待 close。macOS 包装后端不暴露低层 mpv properties 时明确
标为 unavailable，不以空值推断失败。该测试只作起播和运行状态观察，不自动提升真机验收结论。
移动端素材路径与报告回收使用已有 `tool/test_materials.sh` 的设备传输流程；不要把主机
绝对路径直接传给真机。模拟器可作解码诊断，不能代替此处物理显示验收。

Android 可用独立采集入口：

```sh
python3 tool/hdr_android_audit.py --device <ADB设备ID> --run build/hdr-android-<唯一运行名>
```

该入口使用独立 application ID，B64 传入样本清单，ADB reverse 提供仅登记素材的 HTTP
服务，采集期间抓取显示合成状态/系统截图，并回收应用私有目录中的运行属性与渲染截图。
采集结束自动移除本次 ADB reverse；测试包可在取证后单独卸载。
