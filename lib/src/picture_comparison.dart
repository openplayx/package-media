import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Shows a change of the picture next to what it was: a copy of the picture
/// before covers the video and is wiped off along a slanted line. For videos
/// that Flutter draws; native views do it themselves.
class PictureComparison {
  _PictureComparisonViewState? _view;

  /// Covers the video with its current picture. False without one to show.
  Future<bool> hold() async => await _view?._hold() ?? false;

  /// Wipes the copy away; done when the video is visible again.
  Future<void> reveal() async => _view?._reveal();

  /// Removes the copy at once; ends [reveal].
  void release() => _view?._release();
}

class PictureComparisonView extends StatefulWidget {
  const PictureComparisonView({
    super.key,
    required this.comparison,
    required this.child,
  });

  final PictureComparison comparison;
  final Widget child;

  @override
  State<PictureComparisonView> createState() => _PictureComparisonViewState();
}

class _PictureComparisonViewState extends State<PictureComparisonView>
    with SingleTickerProviderStateMixin {
  final _video = GlobalKey();
  late final _progress = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  ui.Image? _before;
  Completer<void>? _revealed;

  @override
  void initState() {
    super.initState();
    widget.comparison._view = this;
    _progress.addStatusListener((status) {
      if (status == AnimationStatus.completed) _release();
    });
  }

  @override
  void didUpdateWidget(PictureComparisonView old) {
    super.didUpdateWidget(old);
    if (old.comparison == widget.comparison) return;
    if (old.comparison._view == this) old.comparison._view = null;
    _drop();
    widget.comparison._view = this;
  }

  Future<bool> _hold() async {
    _release();
    final boundary = _video.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary ||
        !boundary.hasSize ||
        boundary.size.isEmpty ||
        !TickerMode.valuesOf(context).enabled ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return false;
    }
    final ui.Image image;
    try {
      image = await boundary.toImage(
        pixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
      );
    } catch (_) {
      return false; // Not painted yet.
    }
    if (!mounted) {
      image.dispose();
      return false;
    }
    setState(() {
      _before = image;
      _progress.value = 0;
    });
    // On screen before anything changes below it.
    await WidgetsBinding.instance.endOfFrame;
    return mounted && _before == image;
  }

  Future<void> _reveal() async {
    if (_before == null) return;
    final revealed = _revealed = Completer<void>();
    unawaited(_progress.forward(from: 0));
    await revealed.future;
  }

  void _release() {
    if (_before == null) return;
    setState(_drop);
  }

  void _drop() {
    _progress.stop();
    _before?.dispose();
    _before = null;
    _revealed?.complete();
    _revealed = null;
  }

  @override
  void dispose() {
    if (widget.comparison._view == this) widget.comparison._view = null;
    _drop();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    textDirection: TextDirection.ltr,
    children: [
      RepaintBoundary(key: _video, child: widget.child),
      if (_before case final image?)
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: _WipePainter(image, _progress)),
          ),
        ),
    ],
  );
}

class _WipePainter extends CustomPainter {
  _WipePainter(this.before, this.progress) : super(repaint: progress);

  final ui.Image before;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final slant = size.height * 0.18;
    final x =
        -slant +
        (size.width + 2 * slant) * Curves.easeInOut.transform(progress.value);
    final top = Offset(x + slant, 0), bottom = Offset(x - slant, size.height);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.save();
    canvas.clipPath(
      Path()..addPolygon([
        top,
        Offset(size.width + 4 * slant, 0),
        Offset(size.width + 4 * slant, size.height),
        bottom,
      ], true),
    );
    paintImage(
      canvas: canvas,
      rect: Offset.zero & size,
      image: before,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.low,
    );
    canvas.restore();
    canvas.drawLine(
      top,
      bottom,
      Paint()
        ..color = const Color(0x99000000)
        ..strokeWidth = 5
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawLine(
      top,
      bottom,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = 2,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WipePainter old) => old.before != before;
}
