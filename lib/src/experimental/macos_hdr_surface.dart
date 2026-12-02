import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Native Cocoa/EDR host. Creation precedes mpv_initialize so
/// its same-process NSView address can be passed as wid. No texture ID is used.
class MacOSHdrSurface {
  MacOSHdrSurface._(this.id, this.wid);

  static const _channel = MethodChannel('com.alexmercerind/media_kit_video');
  final int id;
  final String wid;
  bool _disposed = false;

  static Future<MacOSHdrSurface> create() async {
    if (!Platform.isMacOS) {
      throw UnsupportedError('Native HDR surfaces require macOS');
    }
    final data = (await _channel.invokeMapMethod<String, dynamic>(
      'ExperimentalHdr.Create',
    ))!;
    return MacOSHdrSurface._(data['id'] as int, data['wid'] as String);
  }

  Widget buildView() => AppKitView(
    viewType: 'com.openplayx/experimental-hdr-surface',
    creationParams: {'id': id},
    creationParamsCodec: const StandardMessageCodec(),
  );

  Future<Map<String, dynamic>> status() async => (await _channel
      .invokeMapMethod<String, dynamic>('ExperimentalHdr.Status', {'id': id}))!;

  /// Call only after mpv has released its reference to the native view.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _channel.invokeMethod<void>('ExperimentalHdr.Dispose', {'id': id});
  }
}

/// Compatibility name for clients of the original prototype.
typedef ExperimentalMacOSHdrSurface = MacOSHdrSurface;
