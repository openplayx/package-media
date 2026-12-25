// Titles, menu and deinterlacing of a DVD with both engines. Make the disc
// with tool/make_menu_dvd.sh, then in example/:
//   flutter test integration_test/disc_menu_test.dart -d macos \
//     --dart-define=OPX_MENU_DVD=/path/to/disc
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

const _disc = String.fromEnvironment('OPX_MENU_DVD');

// The buttons of make_menu_dvd.sh.
const _title1 = Offset(200 / 720, 150 / 576);
const _title2 = Offset(500 / 720, 400 / 576);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<PlayerDiscState> until(
    WidgetTester tester,
    PlayerBackend b,
    String what,
    bool Function(PlayerDiscState) test,
  ) async {
    PlayerDiscState? state;
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      state = await b.getDiscState();
      if (state != null && test(state)) return state;
    }
    fail('$what: title ${state?.current}, menu ${state?.menuActive}');
  }

  // The menu and the film share a subpicture stream but not the palette: the
  // film's subtitle must not get the yellow of the menu's buttons.
  Future<void> expectWhiteSubtitle(WidgetTester tester, MpvBackend b) async {
    final tracks = jsonDecode(await b.getProperty('track-list')) as List;
    final track = tracks.cast<Map<String, dynamic>>().singleWhere(
      (t) => t['type'] == 'sub' && t['src-id'] == 0x21,
    );
    await b.setProperty('sid', '${track['id']}');
    await tester.pump(const Duration(seconds: 2));
    final color = await tester.runAsync(() async {
      final png = await b.takeSnapshot(includeSubtitles: true);
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      final pixels = (await image.toByteData())!;
      final x = image.width ~/ 2, y = image.height * 480 ~/ 576;
      return pixels.getUint32((y * image.width + x) * 4) >> 8;
    });
    for (final shift in [16, 8, 0]) {
      expect(
        (color! >> shift) & 0xff,
        greaterThan(230),
        reason: 'subtitle color ${color.toRadixString(16)}',
      );
    }
  }

  for (final (name, create) in <(String, PlayerBackend Function())>[
    ('libmpv', () => MpvBackend(mpvOptions: const {'ao': 'null'})),
    // VLCKit is built without DVD support; Apple platforms play discs with
    // libmpv only.
    if (!Platform.isMacOS && !Platform.isIOS)
      ('libVLC', () => LibVlcBackend(extraOptions: const ['--aout=dummy'])),
  ]) {
    testWidgets('$name plays titles and menus of a DVD', skip: _disc.isEmpty, (
      tester,
    ) async {
      final b = create();
      await tester.pumpWidget(MaterialApp(home: b.buildVideo()));
      await tester.pump(const Duration(milliseconds: 500));
      await b.open(Uri.directory(_disc).replace(scheme: 'dvd'));
      var state = await until(tester, b, 'open', (s) => s.titles.length == 3);
      final menu = state.titles.singleWhere((t) => t.isMenu).id;
      final films = [
        for (final t in state.titles)
          if (!t.isMenu) t,
      ];
      expect(films.map((t) => t.duration.inSeconds), [20, 12]);

      // The disc plays its menu first, whose buttons are in the second
      // subpicture stream.
      await until(tester, b, 'first menu', (s) => s.menuActive);
      await tester.pump(const Duration(seconds: 1));
      if (b is MpvBackend) {
        final tracks = jsonDecode(await b.getProperty('track-list')) as List;
        final shown = tracks.cast<Map<String, dynamic>>().singleWhere(
          (t) => t['type'] == 'sub' && t['selected'] == true,
        );
        expect(shown['src-id'], 0x21);
      }

      await b.setDiscTitle(films[1].id);
      await until(tester, b, 'title 2', (s) => s.current == films[1].id);
      await b.setDiscTitle(menu);
      await until(tester, b, 'menu', (s) => s.menuActive);
      await tester.pump(const Duration(seconds: 1));

      if (b.supportsDiscPointer) {
        await b.sendDiscPointer(_title1);
        await b.sendDiscPointer(_title1, click: true);
        await until(tester, b, 'click 1', (s) => s.current == films[0].id);
        // Only the Windows libmpv has the palette patch so far.
        if (b is MpvBackend && Platform.isWindows) {
          await expectWhiteSubtitle(tester, b);
        }
        await b.setDiscTitle(menu);
        await until(tester, b, 'menu again', (s) => s.menuActive);
        await tester.pump(const Duration(seconds: 1));
        await b.sendDiscPointer(_title2, click: true);
        await until(tester, b, 'click 2', (s) => s.current == films[1].id);
        await b.setDiscTitle(menu);
        await until(tester, b, 'last menu', (s) => s.menuActive);
        await tester.pump(const Duration(seconds: 1));
      }
      if (b is MpvBackend) {
        expect(await b.getProperty('sub-visibility'), 'yes');
        expect(await b.getProperty('sid'), isNot('no'));
        expect(await b.getProperty('deinterlace'), 'auto');
      }
      await b.sendDiscAction(PlayerDiscAction.right);
      await tester.pump(const Duration(milliseconds: 500));
      await b.sendDiscAction(PlayerDiscAction.select);
      await until(tester, b, 'keys', (s) => s.current == films[1].id);

      for (final mode in PlayerDeinterlace.values) {
        await b.setDeinterlace(mode);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(b.value.status, PlaybackStatus.playing);

      // The title chosen above must not carry over.
      if (b is MpvBackend) {
        await b.open(Uri.directory(_disc).replace(scheme: 'dvd'));
        await until(tester, b, 'reopen', (s) => s.menuActive);
      }
      await tester.pumpWidget(const SizedBox());
      await b.close();
    });
  }
}
