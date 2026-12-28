/// OpenPlayX playback: libVLC and libmpv engines behind one interface, and
/// [RoutedPlayerBackend], which picks the engine per media.
library;

// The playback contract (PlayerBackend and its value types) and the libVLC
// engine.
export 'package:openplayx_playback/playback.dart';

export 'src/mpv_backend.dart';
export 'src/experimental/macos_hdr_surface.dart';
export 'src/routed_backend.dart';
export 'src/subtitle_overlay.dart';

export 'src/macos_mpv_backend.dart';
