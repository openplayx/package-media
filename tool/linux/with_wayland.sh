#!/usr/bin/env bash
# Runs a command in a headless Wayland session (weston) with a silent sound
# device and without X11. Sound matters: without a device mpv reports an error
# for a media that it can neither show nor play, which hides a missing picture.
#   tool/linux/with_wayland.sh COMMAND...
set -euo pipefail
for tool in weston pulseaudio; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 3; }
done
runtime="$(mktemp -d)"
chmod 700 "$runtime"
export XDG_RUNTIME_DIR="$runtime" PULSE_SERVER="unix:$runtime/sound"
weston --backend=headless-backend.so --width=1280 --height=720 --socket=opx-wayland --idle-time=0 > "$runtime/weston.log" 2>&1 &
weston=$!
pulseaudio -n --daemonize=no --exit-idle-time=-1 --load=module-null-sink \
  --load="module-native-protocol-unix auth-anonymous=1 socket=$runtime/sound" > "$runtime/pulseaudio.log" 2>&1 &
pulseaudio=$!
trap 'kill "$weston" "$pulseaudio" 2>/dev/null || true; wait "$weston" "$pulseaudio" 2>/dev/null || true; rm -rf "$runtime"' EXIT
ready() { [ -S "$runtime/opx-wayland" ] && [ -S "$runtime/sound" ]; }
for ((i = 0; i < 50; i++)); do ready && break; sleep 0.2; done
ready || { cat "$runtime/weston.log" "$runtime/pulseaudio.log" >&2; exit 3; }
unset DISPLAY
WAYLAND_DISPLAY=opx-wayland GDK_BACKEND=wayland "$@"
