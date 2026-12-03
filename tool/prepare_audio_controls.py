#!/usr/bin/env python3
"""Generate original CC0 audio controls in a run directory, never download media."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess


def prepare(out):
    out.mkdir(parents=True, exist_ok=False)
    target = out / 'channel-control.mkv'
    # Each 5.1 channel has a distinct tone; two selectable lossless audio tracks.
    frequencies = (300, 400, 500, 60, 700, 800)
    first = '|'.join(f'0.04*sin(2*PI*{hz}*t)' for hz in frequencies)
    second = '|'.join(f'0.04*sin(2*PI*{hz * 1.5}*t)' for hz in frequencies)
    command = ['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i',
               'testsrc2=size=320x240:rate=25:duration=8',
               '-f', 'lavfi', '-i', f'aevalsrc={first}:s=48000:d=8:c=5.1',
               '-f', 'lavfi', '-i', f'aevalsrc={second}:s=48000:d=8:c=5.1',
               '-map', '0:v', '-map', '1:a', '-map', '2:a',
               '-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'truehd',
               '-strict', '-2', '-metadata:s:a:0', 'title=CC0 channel tones A',
               '-metadata:s:a:1', 'title=CC0 channel tones B', str(target)]
    subprocess.run(command, check=True, timeout=60)
    invalid = out / 'invalid-audio.mka'
    invalid.write_bytes(b'OpenPlayX original invalid-media negative control\n' * 20)
    samples = [dict(id='channel-control', path=str(target.resolve())),
               dict(id='invalid-control', path=str(invalid.resolve()), expected_error=True)]
    identity = dict(license='CC0-1.0; original synthetic OpenPlayX control', command=command,
                    audio_tracks=2, input_channels=6, track_a_channel_hz=frequencies,
                    track_b_channel_hz=[f * 1.5 for f in frequencies],
                    limitation='Constant tones and color motion; no AV sync pulse reference or object metadata',
                    samples=[dict(s, sha256=hashlib.sha256(Path(s['path']).read_bytes()).hexdigest())
                             for s in samples])
    (out / 'controls.json').write_text(json.dumps(identity, indent=2) + '\n')
    return samples


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', required=True, type=Path)
    args = parser.parse_args()
    print(json.dumps(prepare(args.run)))
