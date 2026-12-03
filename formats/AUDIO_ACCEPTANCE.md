# ALL-29 高规格音频验收

状态：部分完成，不能标记端到端验收完成。2026-12-03 用户确认目前没有
Apple TV / Android TV 真机和支持目标格式的功放。模拟器、Pixel 9、主机 FFmpeg
以及 package-media 解码通过记录不能替代这些设备的输出验收。

## 2026-12-03 本机组件观察

独立宿主 `example-waudioaudit`，OS 27.2.1 / Build 26B131，运行时读取
mpv v0.42.0-UNKNOWN、FFmpeg 9.1。输出 API 为 CoreAudio，设备选择 auto，
系统默认是 Mac Studio 内置扬声器。所有有效样本均协商为 48 kHz 双声道 PCM，
`audio-channels=auto-safe`、`audio-spdif` 为空。没有启用 bitstream，也没有功放识别证据。

最终组件诊断 1 项集成测试通过（6 组观察），验收门禁 8 项单元测试通过，
Dart 静态分析无问题。机器可读的原始观察、样本测量、控制片生成命令、源码及测试包
指纹见 [audio-observations-20261203.json](audio-observations-20261203.json)。
完整矩阵 check 返回 1（结构有效但未完成），没有把本轮组件诊断提升为端到端通过。

| 样本 | 引擎报告输入 | 输出 | 额外观察 |
|---|---|---|---|
| TrueHD 原始流 | TrueHD / mono | PCM stereo | 循环观察时播放时间报告 0 |
| DTS-HD MA | DTS-HD MA / 7.1(wide) | PCM stereo | 播放时间推进 |
| Atmos 向量 | Dolby TrueHD + Dolby Atmos / 7.1 | PCM stereo | 循环观察时播放时间报告 0；不证明对象输出 |
| DTS:X 向量 | DTS-HD MA + DTS:X / 7.1 | PCM stereo | 循环观察时播放时间报告 0；不证明对象输出 |
| 原创双轨控制片 | TrueHD / 5.1(side) | PCM stereo | 第二轨 aid=2，再恢复 aid=1；播放时间推进 |
| 原创无效输入 | 无音轨 | 无输出参数 | status=error，播放时间为 0 |

原始流的零时间是保留的未解决观察，不能从协商参数推断持续播放已通过。
组件诊断只要求有效音频能报告 codec / 输入和输出 PCM 参数；播放时间推进、切轨
与异常输入断言使用有时间戳的控制片/负向对照。其通过不代表实际可听、声道定位、
音画同步、默认产品路由或最终安装包验收。

原始结果目录：`build/audio-acceptance-20261203`。保留首轮宿主停止、
第二轮 libmikmod 缺少 `libavutil/mem.h` 导致的构建失败，以及第三轮因原始流
零时间断言失败的完整日志。缺失头文件已在 `ffmpeg-package/tool/extra_formats/libmikmod.c`
补齐，后续构建成功。不要把不同重试拼成一次完整发布验收。
最终通过日志为 `flutter-negotiation.log`，观察在 `runtime-negotiation/runtime.json`。

## 验收入口

`audio-samples.json` 固定 TrueHD、DTS-HD MA、Atmos 和 DTS:X 的素材身份，
`tool/audio_acceptance.py` 管理四个素材 × macOS / tvOS / Android TV ×
扬声器 PCM / 蓝牙 PCM / HDMI PCM / HDMI 多声道 / HDMI bitstream / HDMI 空间元数据，
共 72 条记录。所有未实测项均保留 `unverified`，没有设备不等于格式不受支持。

```sh
python3 tool/audio_acceptance.py init --run build/audio-acceptance-<唯一名称>
python3 tool/audio_acceptance.py check --run build/audio-acceptance-<唯一名称>
python3 -m unittest discover -s tool -p test_audio_acceptance.py
```

init 只读取本地素材，校验 SHA-256、codec 和声道数并记录 ffprobe 输出。
check 退出码 0 表示全矩阵已验收，1 表示仍有未验证项，2 表示证据或结构错误。
空执行、缺项、重复项、篡改来源或证据、缺少版本和设备信息均不能通过。
init 成功不表示能力通过。不同安装包、设备或连接路径建立新的 run，不覆盖旧证据。

每条记录的 context 保存 App commit、安装包 SHA-256、实际后端版本、依赖清单、OS、
播放设备、输出设备、完整连接路径、功放显示、输出声道数、降级、时间、测试者和真机标志。
checks 分列解码、实际可听信号、声道定位、音画同步、切轨、异常输入、功放格式与空间元数据。
HDMI bitstream 必须有功放格式证据，HDMI 空间输出还必须有空间元数据证据；
其余场景不用功放或对象元数据的检查可保留未验证。
supported 要求适用项均通过；unsupported 必须有实际失败的适用检查。
每项观察附证据文件的相对路径和 SHA-256，文件必须在 run 内。

## 素材资格限制

固定清单优先复用已有回归素材，不把素材存在视为完整验收资格：

- 原创 TrueHD 是单声道合成音，不能验证多声道定位。
- FATE 的 DTS-HD MA 是八声道向量，来源记录标注混合上游许可，仍需具体权利审查。
- Atmos 仅解码出 5120 帧 / 48 kHz（约 0.107 秒），DTS:X 为 1024 帧 / 48 kHz
  （约 0.021 秒）。它们能观察解析与 PCM 解码，缺少已知可听声道/对象参考，不能证明空间输出。
- DTS:X 向量的参考 PCM LFE 为零；不能要求每个声道都有非零信号，更不能从八个 PCM
  声道推断 7.1.4 对象输出成功。

清单的 `qualification_blocker` 阻止用以上局限样本得出完整支持或不支持结论。
需补具有明确使用权、已知声道和对象事件、代表性时长、可听对白/音效及同步参考的素材。
更换素材时更新来源/许可、hash、codec、声道和资格说明，重新 init，不沿用旧结果。

## 原创控制素材与组件诊断

```sh
python3 tool/prepare_audio_controls.py --run build/audio-controls-<唯一名称>
```

生成 CC0 的八秒 H.264 + 两条 TrueHD 5.1 音轨，以及无效输入对照。
第一条轨道按 FFmpeg 5.1 顺序使用 300 / 400 / 500 / 60 / 700 / 800 Hz，第二条均乘 1.5。
命令、路径和文件 SHA-256 记录在 `controls.json`。
这里只生成可听声道/切轨控制素材，没有对象元数据或音画同步脉冲，不能替代 Atmos / DTS:X 片源。
大文件只在忽略的 build 目录生成；不要提交下载的上游片源。

`example/integration_test/audio_output_audit_test.dart` 在系统音频输出运行 MpvBackend，
记录 mpv/FFmpeg 实际版本、codec、输入和输出 PCM 参数、音频输出 API、设备清单、
直通设置及音轨 ID。短向量重复播放以采集属性；两轨控制片切到第二轨再恢复，
无效输入必须报告错误且不能推进播放时间。

```sh
flutter test integration_test/audio_output_audit_test.dart -d macos \
  --dart-define=OPX_AUDIO_SAMPLES=/absolute/run/audit-with-controls.json \
  --dart-define=OPX_AUDIO_REPORT=/absolute/run/runtime
```

测试清单为非空 JSON 数组，每项含 id/path，无效输入另带 expected_error=true。
实际 App 默认路由、最终安装包、物理可听信号、声道定位、AV 同步和功放识别需独立验收。
audio-out-params 和 current-ao 只表明组件协商结果；不能自动把矩阵提升为 supported。

## 设备验收步骤

1. 固定最终 App 包和依赖版本，核对设备实际安装包身份，在 App 内读取实际后端版本。
2. 核对片源许可、hash、轨道顺序、声道/对象参考与可听预期。
3. 每个平台先验证扬声器和蓝牙的可听输出、降级和异常输入；保留未测原因。
4. 接功放时记录电视/eARC/HDMI/转接器完整链路和系统音频配置。
5. 分别验证 PCM 立体声、多声道 PCM、bitstream 与空间元数据；拍摄功放识别和声道模式，
   按参考事件逐声道/对象试听。解码为 PCM 不能证明 TrueHD / DTS-HD bitstream 或对象保留。
6. 使用有同步参考的影片测量音画偏差，播放中切轨并恢复，检查丢声、爆音、降级和异常恢复。
7. 把观察、限制和证据 hash 填入矩阵，运行 check；支持、不支持、未验证分列。

ALL-64、ALL-62 已取消归档；素材身份工作应对接 ALL-141/142，版本和分层报告应对接
ALL-139/140。当前本文件提供验收入口，没有据此宣称这些承接任务已完成。
