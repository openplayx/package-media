import 'dart:async';
import 'dart:convert';
import 'dart:io';

// Keep this optional example usable with older Flutter SDKs as well.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Local, opt-in prototype host; the main OpenPlayX application is unaffected.
void main() => runApp(const MaterialApp(home: HdrPrototype()));

class HdrPrototype extends StatefulWidget {
  const HdrPrototype({super.key});
  @override
  State<HdrPrototype> createState() => _HdrPrototypeState();
}

class _HdrPrototypeState extends State<HdrPrototype> {
  static const path = String.fromEnvironment('OPX_HDR_MEDIA');
  MpvBackend? backend;
  ExperimentalMacOSHdrSurface? surface;
  String mode = 'gpu-next';
  bool busy = false;
  bool metadata = true;
  String status = '';
  Timer? timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => switchMode(mode));
    timer = Timer.periodic(const Duration(seconds: 1), (_) => refreshStatus());
  }

  void changed() {
    if (mounted) setState(() {});
  }

  Future<void> refreshStatus() async {
    final player = backend;
    if (busy || player == null) return;
    try {
      final data = <String, dynamic>{
        'mode': mode,
        'metadataEnabled': metadata,
        'vo': await player.getProperty('current-vo'),
        'decoder': await player.getProperty('hwdec-current'),
        'toneMapping': await player.getProperty('tone-mapping'),
        if (surface != null) 'nativeSurface': await surface!.status(),
      };
      if (mounted && identical(player, backend)) {
        setState(
          () => status = const JsonEncoder.withIndent('  ').convert(data),
        );
      }
    } catch (_) {
      /* Ignore a status poll racing disposal. */
    }
  }

  Future<void> switchMode(String next) async {
    if (busy || !mounted) return;
    if (!Platform.isMacOS || path.isEmpty) {
      setState(
        () => status = '请在 macOS 运行，并传入 --dart-define=OPX_HDR_MEDIA=/视频绝对路径',
      );
      return;
    }
    setState(() {
      busy = true;
      mode = next;
      status = '正在创建显示出口…';
    });
    final old = backend;
    backend = null;
    surface = null;
    old?.removeListener(changed);
    old?.dispose();
    if (old != null) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    ExperimentalMacOSHdrSurface? host;
    MpvBackend? player;
    try {
      if (next == 'native') host = await ExperimentalMacOSHdrSurface.create();
      final screen = await host?.status();
      final headroom = (screen?['headroom'] as num?)?.toDouble() ?? 1;
      player = MpvBackend(
        experimentalMacOSRenderer: next == 'gpu' ? 'gpu' : 'gpu-next',
        experimentalMacOSSurface: host,
        mpvOptions: {
          'vf': 'format=hdr10plus=${metadata ? 'yes' : 'no'}',
          if (next != 'gpu') 'tone-mapping': 'st2094-40',
          'hdr-compute-peak': 'no',
          if (host != null) ...{
            'cocoa-cb-output-csp': 'bt.2100-pq',
            'target-prim': 'bt.2020',
            'target-trc': 'pq',
            'target-peak': '${(203 * headroom).round()}',
          },
        },
      );
      if (!mounted) {
        player.dispose();
        return;
      }
      backend = player;
      surface = host;
      player.addListener(changed);
      setState(() {});
      await player.open(Uri.file(path));
    } catch (error) {
      player?.dispose();
      if (player == null) await host?.dispose();
      if (mounted) {
        setState(() {
          backend = null;
          surface = null;
          status = '$error';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
      await refreshStatus();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    backend?.removeListener(changed);
    backend?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = backend;
    final duration = player?.value.duration.inMilliseconds ?? 0;
    final position = player?.value.position.inMilliseconds ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('OpenPlayX HDR 原型验证')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final item in const {
                  'gpu': '现有输出',
                  'gpu-next': 'HDR10+ 动态映射',
                  'native': '原生 EDR 输出',
                }.entries)
                  ChoiceChip(
                    label: Text(item.value),
                    selected: mode == item.key,
                    onSelected: busy ? null : (_) => switchMode(item.key),
                  ),
                FilterChip(
                  label: const Text('使用 HDR10+ 动态元数据'),
                  selected: metadata,
                  onSelected: busy
                      ? null
                      : (value) {
                          metadata = value;
                          switchMode(mode);
                        },
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('原型不代表最终 HDR 认证。实体亮度取决于屏幕；当前原生输出以创建时的显示能力设置目标亮度。'),
            ),
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(
                    color: Colors.black,
                    child: player == null
                        ? const SizedBox()
                        : PlayerVideoView(backend: player),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                IconButton(
                  onPressed: player == null || busy
                      ? null
                      : () => player.value.status == PlaybackStatus.playing
                            ? player.pause()
                            : player.play(),
                  icon: Icon(
                    player?.value.status == PlaybackStatus.playing
                        ? Icons.pause
                        : Icons.play_arrow,
                  ),
                ),
                Expanded(
                  child: Slider(
                    min: 0,
                    max: duration > 0 ? duration.toDouble() : 1,
                    value: position
                        .clamp(0, duration > 0 ? duration : 1)
                        .toDouble(),
                    onChanged: duration <= 0 || busy
                        ? null
                        : (ms) =>
                              player!.seek(Duration(milliseconds: ms.round())),
                  ),
                ),
                Text(
                  '${(position / 1000).toStringAsFixed(1)} / ${(duration / 1000).toStringAsFixed(1)} s',
                ),
              ],
            ),
            SizedBox(
              height: 120,
              child: SingleChildScrollView(
                child: SelectableText(
                  status,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
