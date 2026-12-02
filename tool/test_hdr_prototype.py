#!/usr/bin/env python3
"""Run an isolated four-arm macOS HDR10+ rendering experiment.

Uses a local original HDR10+ file. FF Pictures' one-minute metadata test is
the reference fixture (https://ff.de/hdr10plus-metadata-test/).
No videos are downloaded or modified by this script.
"""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import subprocess

from verify_hdr_prototype import verify


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--media', type=Path, required=True)
    parser.add_argument('--report', type=Path, required=True,
                        help='new/empty output directory; never reuse old captures')
    parser.add_argument('--times', default='15,25,35', help='comma-separated seconds')
    parser.add_argument('--native', action='store_true', help='also check native Cocoa/EDR surface')
    args = parser.parse_args()
    media, report = args.media.resolve(), args.report.resolve()
    if not media.is_file():
        parser.error(f'missing source: {media}')
    if report.exists() and any(report.iterdir()):
        parser.error('report directory is not empty; choose a new directory')
    times = [round(float(t) * 1000) for t in args.times.split(',')]
    if len(set(times)) < 2 or min(times) < 0:
        parser.error('times must contain at least two distinct nonnegative seconds')
    report.mkdir(parents=True, exist_ok=True)
    root = Path(__file__).resolve().parents[1]
    with media.open('rb') as source:
        digest = hashlib.file_digest(source, 'sha256').hexdigest()
    run = {'source': str(media), 'sha256': digest,
           'times_ms': times, 'date': datetime.datetime.now().astimezone().isoformat()}
    (report / 'run.json').write_text(json.dumps(run, indent=2) + '\n')

    def launch(test, name, samples):
        path = report / f'{name}-samples.json'
        path.write_text(json.dumps(samples, indent=2) + '\n')
        print(f'Running {name}', flush=True)
        with (report / f'{name}-flutter.log').open('w') as log:
            subprocess.run(['flutter', 'test', test, '-d', 'macos',
                            f'--dart-define=OPX_HDR_SAMPLES={path}',
                            f'--dart-define=OPX_HDR_REPORT={report}'],
                           cwd=root / 'example', stdout=log, stderr=subprocess.STDOUT, check=True)

    for renderer in ('gpu', 'gpu-next'):
        for drop in (False, True):
            name = f"{renderer}-{'drop' if drop else 'preserve'}"
            sample = {'id': name, 'path': str(media), 'times_ms': times,
                      'drop_dynamic': drop, 'renderer': renderer,
                      # showinfo sees decoded planes before the metadata filter.
                      'hwdec': 'videotoolbox-copy', 'frame_checksums': True}
            if renderer == 'gpu-next':
                sample['tone_mapping'] = 'st2094-40'
            launch('integration_test/hdr_dynamic_metadata_test.dart', name, [sample])
    result = verify(report)
    (report / 'metadata-effect.json').write_text(json.dumps(result, indent=2) + '\n')
    if args.native:
        launch('integration_test/macos_hdr_surface_test.dart', 'native-input',
               [{'id': 'native-input', 'path': str(media)}])
    print(f'PASS: HDR10+ metadata-driven mapping verified. Evidence: {report}', flush=True)
    print('Physical display luminance is not measured by this experiment.')


if __name__ == '__main__':
    main()
