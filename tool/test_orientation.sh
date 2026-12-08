#!/usr/bin/env bash
# Unit/GPU regression plus an optional actual-display matrix.
# tool/test_orientation.sh --unit
# tool/test_orientation.sh DEVICE OUTPUT --platform=android --engines=auto,vlc
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
python3 -m unittest discover -s tool -p 'test_*orientation*.py'
cd example
flutter test test/orientation_pixels_test.dart
if [ "${1:---unit}" != --unit ]; then
  exec dart run tool/test_video_orientation.dart "$@"
fi
