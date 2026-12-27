#!/usr/bin/env bash
# Builds the frame interpolation engine (native/interpolation) that mpv's
# vf_interpolate loads: one library with ncnn inside, for x86_64 Linux.
#   tool/build_interpolation.sh OUTPUT_DIR
set -euo pipefail
out="${1:?usage: build_interpolation.sh OUTPUT_DIR}"
root="$(cd "$(dirname "$0")/.." && pwd)"
NCNN_GIT_URL=https://github.com/Tencent/ncnn.git
NCNN_REVISION=404c75f8d12363ec33efeea32c78664f69bbf09d

source_dir="$root/third_party/downloads/ncnn-$NCNN_REVISION"
if [ ! -f "$source_dir/.complete" ]; then
  rm -rf "$source_dir"
  git init -q "$source_dir"
  git -C "$source_dir" remote add origin "$NCNN_GIT_URL"
  git -C "$source_dir" fetch -q --depth 1 origin "$NCNN_REVISION"
  git -C "$source_dir" checkout -q --detach FETCH_HEAD
  git -C "$source_dir" submodule --quiet update --init --depth 1 glslang
  touch "$source_dir/.complete"
fi

build="$root/third_party/mpv-build/linux-x86_64/interpolation"
mkdir -p "$build" "$out"
if ! { cmake -S "$root/native/interpolation" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DNCNN_SOURCE="$source_dir" && cmake --build "$build" --target opx_interp opx_interp_check; } > "$build.log" 2>&1; then
  tail -40 "$build.log" >&2; exit 1
fi
strip -o "$out/libopx_interp.so" "$build/libopx_interp.so"
# The library must load anywhere: Vulkan's loader is opened when used.
foreign="$(objdump -p "$out/libopx_interp.so" | sed -n 's/^ *NEEDED *//p' | grep -vxE 'lib(c|m|dl|pthread)\.so\.[0-9]+|ld-linux-x86-64\.so\.2' || true)"
[ -z "$foreign" ] || { echo "libopx_interp.so needs $(echo $foreign)" >&2; exit 1; }
