#!/usr/bin/env python3
"""Generate original, tiny orientation fixtures; no external downloads."""
import argparse
import base64
import json
import hashlib
import math
from array import array
from pathlib import Path
import subprocess


def prepare(output: Path):
    output.mkdir(parents=True, exist_ok=True)
    cases = []
    for name, width, height, transfer in [
        ('sdr-landscape', 320, 160, None),
        ('sdr-portrait', 160, 320, None),
        ('hdr10', 320, 160, 'smpte2084'),
        ('hlg', 320, 160, 'arib-std-b67'),
    ]:
        path = output / f'{name}.mp4'
        boxes = ','.join(
            f'drawbox=x={x}:y={y}:w={width//2}:h={height//2}:c={color}:t=fill'
            for x, y, color in [(0, 0, 'red'), (width//2, 0, 'lime'),
                                (0, height//2, 'blue'), (width//2, height//2, 'yellow')])
        filters = boxes
        codec = ['-c:v', 'libx264', '-pix_fmt', 'yuv420p']
        source = ['-f', 'lavfi', '-i', f'color=c=black:s={width}x{height}:r=4:d=4']
        if transfer:
            # Convert 100-nit linear BT.709 primaries to BT.2020, then apply
            # ST 2084 / ARIB STD-B67 OETF. This avoids depending on zscale.
            matrix = [(0.627404, 0.329283, 0.043313),
                      (0.069097, 0.919540, 0.011362),
                      (0.016391, 0.088013, 0.895595)]
            def oetf(value):
                if transfer == 'smpte2084':
                    power = (value * .01) ** (2610/16384)
                    return ((3424/4096 + 2413/128 * power) / (1 + 2392/128 * power)) ** (2523/32)
                value *= .1
                a, b, c = .17883277, .28466892, .55991073
                return math.sqrt(3*value) if value <= 1/12 else a*math.log(12*value-b)+c
            rgb709 = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0)]
            pixels = [tuple(round(oetf(sum(a*b for a,b in zip(row,color)))*65535)
                            for row in matrix) for color in rgb709]
            raw = array('H')
            for y in range(height):
                for x in range(width):
                    raw.extend(pixels[(0 if y < height//2 else 2)+(0 if x < width//2 else 1)])
            import sys
            if sys.byteorder != 'little': raw.byteswap()
            raw_path = output/f'{name}.rgb48le'
            raw_path.write_bytes(raw.tobytes())
            source = ['-stream_loop', '-1', '-f', 'rawvideo', '-pixel_format', 'rgb48le',
                      '-video_size', f'{width}x{height}', '-framerate', '4', '-i', str(raw_path), '-t', '4']
            filters = 'scale=out_color_matrix=bt2020:out_range=tv,format=yuv420p10le'
            codec = ['-c:v', 'libx265', '-x265-params',
                     'pools=1:frame-threads=1:log-level=error:colorprim=9:colormatrix=9:transfer='
                     + ('16' if transfer == 'smpte2084' else '18'),
                     '-tag:v', 'hvc1', '-color_primaries', 'bt2020', '-color_trc', transfer,
                     '-colorspace', 'bt2020nc']
        if name == 'sdr-landscape':
            # With sound: mpv goes on with the audio alone when it finds no
            # video output, but reports an error for a silent video.
            source += ['-f', 'lavfi', '-i', 'sine=frequency=440:duration=4']
            codec += ['-c:a', 'aac']
        subprocess.run(['ffmpeg', '-v', 'error', *source, '-vf', filters,
                        *codec, '-y', str(path)], check=True)
        if transfer:
            stream = json.loads(subprocess.check_output(['ffprobe', '-v', 'error',
                '-select_streams', 'v:0', '-show_streams', '-of', 'json', str(path)]))['streams'][0]
            if (stream.get('color_primaries'), stream.get('color_transfer'), stream.get('pix_fmt')) != ('bt2020', transfer, 'yuv420p10le'):
                raise RuntimeError(f'{path}: HDR bitstream metadata was not written')
        cases.append(dict(id=name, file=path.name, width=width, height=height,
                          colors=['red', 'green', 'blue', 'yellow']))
    # Display-matrix rotation is counterclockwise, as verified against ffmpeg's
    # decoded reference below. Deliberately leave the encoded pixels unchanged.
    rotations = [(90, ['green', 'yellow', 'red', 'blue']),
                 (180, ['yellow', 'blue', 'green', 'red']),
                 (270, ['blue', 'red', 'yellow', 'green'])]
    for angle, colors in rotations:
        path = output / f'rotate-{angle}.mp4'
        subprocess.run(['ffmpeg', '-v', 'error', '-display_rotation', str(angle),
                        '-i', str(output/'sdr-landscape.mp4'),
                        '-c', 'copy', '-an', '-y', str(path)], check=True)
        probe = json.loads(subprocess.check_output(['ffprobe', '-v', 'error',
            '-select_streams', 'v:0', '-show_entries', 'stream_side_data', '-of', 'json', str(path)]))
        rotations_found = [s.get('rotation') for s in probe['streams'][0].get('side_data_list', [])]
        if not any(r is not None and r % 360 == angle for r in rotations_found):
            raise RuntimeError(f'{path}: rotation matrix was not written')
        width, height = (160, 320) if angle % 180 else (320, 160)
        cases.append(dict(id=f'rotate-{angle}', file=path.name, width=width, height=height, colors=colors))
    # Save ffmpeg reference frames so both metadata expectations and generated
    # media can be independently inspected, rather than trusting the renderer.
    for case in cases:
        subprocess.run(['ffmpeg', '-v', 'error', '-i', str(output/case['file']),
                        '-frames:v', '1', '-y', str(output/f"{case['id']}-reference.png")], check=True)
        if case['id'] not in ['hdr10', 'hlg']:
            raw = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', str(output/case['file']),
                '-frames:v', '1', '-vf', 'scale=4:4:flags=neighbor', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'])
            actual = []
            for x, y in [(1,1), (3,1), (1,3), (3,3)]:
                r,g,b = raw[(y*4+x)*3:(y*4+x)*3+3]
                actual.append('yellow' if r>b+60 and g>b+60 and abs(r-g)<30
                              else ['red','green','blue'][[r,g,b].index(max(r,g,b))])
            if actual != case['colors']:
                raise RuntimeError(f"{case['id']}: decoded reference {actual} != {case['colors']}")
        case['bytes'] = base64.b64encode((output/case['file']).read_bytes()).decode()
        case['sha256'] = hashlib.sha256((output/case['file']).read_bytes()).hexdigest()
    (output/'cases.json').write_text(json.dumps(cases, indent=2)+'\n')
    return cases


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    cases = prepare(args.output)
    print(f'Prepared {len(cases)} orientation fixtures in {args.output}')
