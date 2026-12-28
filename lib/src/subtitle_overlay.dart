import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Tells the subtitles in a video widget what the viewer sees of it. The
/// widget may be larger than its [view] (a cropped or zoomed picture), be
/// stretched, or be covered by controls. It is centered in the view.
class SubtitleStage extends InheritedWidget {
  const SubtitleStage({
    super.key,
    required this.view,
    this.stretch = 1,
    this.clearance = 0,
    required super.child,
  });

  /// The visible area, turned like the video.
  final Size view;

  /// Horizontal scale applied around the video widget, undone for the text.
  final double stretch;

  /// Height at the bottom of [view] that controls or the system use.
  final double clearance;

  static SubtitleStage? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SubtitleStage>();

  @override
  bool updateShouldNotify(SubtitleStage old) =>
      old.view != view || old.stretch != stretch || old.clearance != clearance;
}

/// Size and place of text subtitles in a view.
@immutable
class SubtitleLayout {
  const SubtitleLayout({
    required this.fontSize,
    required this.bottom,
    required this.maxWidth,
  });

  /// [picture] is the shown size of the video, centered in [view] and larger
  /// than it when cropped.
  ///
  /// Sizes follow the largest 16:9 picture that fits the view, so that wide
  /// films do not get smaller subtitles than other videos.
  factory SubtitleLayout.of({
    required Size view,
    required Size picture,
    double scale = 1,
    double clearance = 0,
  }) {
    final reference = math.min(view.height, view.width * 9 / 16);
    final bar = math.max(0.0, (view.height - picture.height) / 2);
    return SubtitleLayout(
      fontSize: math.max(minFontSize, reference * fontShare) * scale,
      bottom: math.max(
        bar + reference * marginShare,
        math.min(clearance, view.height / 2),
      ),
      // Upright videos in a wide view may use some room beside the picture.
      maxWidth:
          widthShare *
          math.min(view.width, math.max(picture.width, reference * 4 / 3)),
    );
  }

  static const fontShare = 0.045, marginShare = 0.05, widthShare = 0.85;
  static const minFontSize = 16.0;

  final double fontSize, bottom, maxWidth;
}

/// Draws the text subtitles of a video above its picture. Fills the video
/// widget, in which the picture is fitted and centered.
class SubtitleOverlay extends StatelessWidget {
  const SubtitleOverlay({
    super.key,
    required this.text,
    required this.videoSize,
    this.scale = 1,
  });

  final String text;
  final Size? videoSize;

  /// Size chosen by the viewer; 1 is normal.
  final double scale;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final box = constraints.biggest;
      final stage = SubtitleStage.maybeOf(context);
      final view = stage?.view ?? box;
      if (box.isEmpty || view.isEmpty || !box.isFinite || !view.isFinite) {
        return const SizedBox.shrink();
      }
      final stretch = stage?.stretch ?? 1;
      final video = videoSize;
      final fitted = video == null || video.isEmpty
          ? box
          : applyBoxFit(BoxFit.contain, video, box).destination;
      final layout = SubtitleLayout.of(
        view: view,
        picture: Size(fitted.width * stretch, fitted.height),
        scale: scale,
        clearance: stage?.clearance ?? 0,
      );
      return IgnorePointer(
        child: OverflowBox(
          minWidth: view.width,
          maxWidth: view.width,
          minHeight: view.height,
          maxHeight: view.height,
          child: Transform.scale(
            scaleX: 1 / stretch,
            scaleY: 1,
            child: AnimatedPadding(
              duration: MediaQuery.maybeDisableAnimationsOf(context) ?? false
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              padding: EdgeInsets.only(bottom: layout.bottom),
              child: Align(
                alignment: Alignment.bottomCenter,
                // Many large lines shrink instead of leaving the view.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: layout.maxWidth),
                    child: SubtitleText(text, fontSize: layout.fontSize),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Subtitle text as the player draws it: white with a thin black outline and
/// a soft shadow, readable on any picture without a box behind it.
class SubtitleText extends StatelessWidget {
  const SubtitleText(this.text, {super.key, required this.fontSize});

  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ].join('\n');
    if (shown.isEmpty) return const SizedBox.shrink();
    final style = TextStyle(
      inherit: true,
      fontSize: fontSize,
      height: 1.3,
      letterSpacing: 0,
      wordSpacing: 0,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.none,
    );
    Widget line(TextStyle style) => Text(
      shown,
      textAlign: TextAlign.center,
      // The size follows the picture and the viewer's own setting.
      textScaler: TextScaler.noScaling,
      style: style,
    );
    return Stack(
      alignment: Alignment.center,
      children: [
        ExcludeSemantics(
          child: line(
            style.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeJoin = StrokeJoin.round
                ..strokeWidth = math.max(1.5, fontSize * 0.09)
                ..color = const Color(0xE6000000),
              shadows: [
                Shadow(
                  color: const Color(0x99000000),
                  blurRadius: fontSize * 0.12,
                  offset: Offset(0, fontSize * 0.04),
                ),
              ],
            ),
          ),
        ),
        line(style.copyWith(color: const Color(0xFFFFFFFF))),
      ],
    );
  }
}
