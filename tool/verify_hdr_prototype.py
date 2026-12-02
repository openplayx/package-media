#!/usr/bin/env python3
"""Verify paired HDR prototype render captures. Requires ffmpeg, no pip deps.

This verifies metadata-driven tone mapping, not physical HDR light output.
The report must contain gpu/gpu-next × preserve/drop results from
hdr_dynamic_metadata_test.dart, using the same original video frames.
"""
import argparse
import array
import hashlib
import json
from pathlib import Path
import re
import subprocess


def pixels(path):
    data = subprocess.run(
        ['ffmpeg', '-v', 'error', '-i', str(path), '-frames:v', '1',
         '-pix_fmt', 'rgb48le', '-f', 'rawvideo', '-'],
        check=True, capture_output=True,
    ).stdout
    result = array.array('H')
    result.frombytes(data)
    return result


def verify(report):
    observations = {}
    source_hashes = {}
    for renderer in ('gpu', 'gpu-next'):
        kept = json.loads((report / f'{renderer}-preserve-runtime.json').read_text())
        removed = json.loads((report / f'{renderer}-drop-runtime.json').read_text())
        if not kept.get('capture_checks_passed') or not removed.get('capture_checks_passed'):
            raise ValueError(f'{renderer}: capture run did not pass')
        a = {c['requested_ms']: c for c in kept['captures']}
        b = {c['requested_ms']: c for c in removed['captures']}
        if not a or a.keys() != b.keys():
            raise ValueError(f'{renderer}: incomplete time points')
        comparisons = {}
        rendered_hashes = set()
        for time in a:
            # gpu-next also tone-maps screenshot-raw/video. Those PNGs are
            # NOT valid raw-source identities. Use showinfo, placed before
            # the metadata-only format filter, on decoded source planes.
            def source_checksum(mode):
                log = (report / f'{renderer}-{mode}-mpv.log').read_text()
                values = set()
                for match in re.finditer(r'pts_time:([\d.]+).*?checksum:([0-9A-F]+)', log):
                    if abs(float(match[1]) * 1000 - time) < 0.01:
                        values.add(match[2])
                if len(values) != 1:
                    raise ValueError(f'{renderer}-{mode} at {time}: missing/ambiguous input checksum')
                return values.pop()
            digest = source_checksum('preserve')
            if digest != source_checksum('drop'):
                raise ValueError(f'{renderer} at {time}: source frames differ')
            if time in source_hashes and source_hashes[time] != digest:
                raise ValueError(f'{time}: source frames differ between renderers')
            source_hashes[time] = digest
            out_a = pixels(report / a[time]['png'])
            out_b = pixels(report / b[time]['png'])
            if not out_a or len(out_a) != len(out_b):
                raise ValueError(f'{renderer} at {time}: output size mismatch')
            delta = [abs(x - y) for x, y in zip(out_a, out_b)]
            rendered_hashes.add(hashlib.sha256(out_a.tobytes()).hexdigest())
            comparisons[time] = {
                'source_frame_checksum': digest,
                'changed_channels': sum(d > 0 for d in delta),
                'channels': len(delta),
                'max_delta_16bit': max(delta),
                'mean_delta_16bit': sum(delta) / len(delta),
            }
        observations[renderer] = comparisons
        if renderer == 'gpu-next' and len(rendered_hashes) < 2:
            raise ValueError('gpu-next output never changed across time points; reject stale captures')
    if observations['gpu'].keys() != observations['gpu-next'].keys():
        raise ValueError('renderers used different time points')
    for time, dynamic in observations['gpu-next'].items():
        baseline = observations['gpu'][time]['mean_delta_16bit']
        # Require an effect well above rounding/dither noise over many pixels.
        if dynamic['mean_delta_16bit'] <= baseline + 64 or dynamic['changed_channels'] < 1000:
            raise ValueError(f'{time}: no significant metadata-driven rendering effect')
    return {'dynamic_mapping_verified': True,
            'physical_hdr_output': 'unmeasured', 'comparisons': observations}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    args = parser.parse_args()
    result = verify(args.report)
    (args.report / 'metadata-effect.json').write_text(json.dumps(result, indent=2) + '\n')
    for time, row in result['comparisons']['gpu-next'].items():
        print(f"{time} ms: metadata changes {row['changed_channels']}/{row['channels']} "
              f"channels; mean difference {row['mean_delta_16bit']:.2f}/65535")
    print('PASS: HDR10+ metadata affects gpu-next output; source frames match.')
