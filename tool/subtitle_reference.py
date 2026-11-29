"""Decode source-specific reference grids; no player output is used as gold."""
import functools
import pathlib
import subprocess


@functools.lru_cache(maxsize=256)
def reference_grids(path: str, modified_ns: int) -> dict:
    del modified_ns  # part of the cache key; regenerating a source invalidates it
    proc = subprocess.run([
        'ffmpeg', '-v', 'error', '-i', path, '-t', '8.5',
        '-map', '0:v:0', '-an', '-sn', '-dn', '-vf',
        'fps=4,crop=iw*0.76:ih*0.60:iw*0.06:ih*0.05,scale=16:9:flags=area',
        '-pix_fmt', 'rgb24', '-f', 'rawvideo', 'pipe:1',
    ], capture_output=True, timeout=60)
    stride = 16 * 9 * 3
    if proc.returncode or len(proc.stdout) < stride * 34:
        raise ValueError(f'Cannot decode {pathlib.Path(path).name} reference window')
    frames = [list(proc.stdout[i:i + stride]) for i in range(0, len(proc.stdout), stride)]
    # Startup and post-seek captures happen while playback is progressing.
    # Match only a bounded time window, rather than one unrelated moving frame.
    return {'start': frames[:13], 'seek': frames[28:34]}
