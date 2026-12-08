import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Physical Apple TV host, where the iOS integration_test plugin is unavailable.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final backend = createMpvBackend();
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox.expand(child: PlayerVideoView(backend: backend)),
    ),
  );
  await WidgetsBinding.instance.endOfFrame;
  final uri = Uri.file('${Directory.systemTemp.parent.path}/Documents/hlg.mkv');
  try {
    await backend.open(uri);
    await Future<void>.delayed(const Duration(seconds: 15));
    final output = backend.value.videoOutput;
    final native = backend is MpvBackend
        ? await const MethodChannel('com.alexmercerind/media_kit_video')
              .invokeMapMethod<String, dynamic>('VideoOutput.HdrStatus', {
                'handle': '${await backend.pictureInPictureHandle()}',
              })
        : null;
    stdout.writeln(
      'NATIVE_HDR_REPORT ${jsonEncode({'source': output.source, 'hdr': output.hdr, 'renderer': output.renderer, 'native': native, 'position': backend.value.position.inMilliseconds})}',
    );
    if (output.source != 'HLG' ||
        (native?['pqFramesDelivered'] as num? ?? 0) < 1) {
      throw StateError('Native HLG/PQ presentation was not observed');
    }
  } finally {
    runApp(const SizedBox());
    await WidgetsBinding.instance.endOfFrame;
    await backend.close();
  }
  stdout.writeln('OPX_DONE');
  exit(0);
}
