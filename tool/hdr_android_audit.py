#!/usr/bin/env python3
"""Run the default-route HDR observer on an explicitly selected Android device."""
import argparse
import base64
import json
from pathlib import Path
import re
import shutil
import subprocess
import time

import hdr_acceptance as ledger
from material_transport import AndroidMaterials
from test_materials import prepare_project

PACKAGE = 'com.openplayx.hdr_audit'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', required=True)
    parser.add_argument('--run', required=True, type=Path)
    args = parser.parse_args()
    out = args.run.resolve()
    pack = ledger.ROOT.parent / 'test-materials/playback'
    catalog = json.loads(ledger.CATALOG.read_text())
    ledger.initialize(out, pack, catalog)
    inventory = json.loads((out / 'acceptance.json').read_text())
    if not all(s['available'] for s in inventory['samples']):
        raise SystemExit('Missing or mismatched fixed samples; see acceptance.json')

    def adb(*command, binary=False):
        return subprocess.run(['adb', '-s', args.device, *command], check=True,
                              capture_output=True, text=not binary, timeout=45).stdout

    for name, command in {
        'model': ('shell', 'getprop', 'ro.product.model'),
        'os': ('shell', 'getprop', 'ro.build.version.release'),
        'build': ('shell', 'getprop', 'ro.build.fingerprint'),
        'display-before': ('shell', 'dumpsys', 'display'),
        'battery-before': ('shell', 'dumpsys', 'battery'),
    }.items():
        (out / f'{name}.txt').write_text(adb(*command))
    # A separate application ID protects the existing user/test applications.
    project = prepare_project('hdrandroid', None)
    gradle = project / 'android/app/build.gradle.kts'
    gradle.write_text(gradle.read_text().replace(
        'applicationId = "com.openplayx.openplayx_media_example"',
        f'applicationId = "{PACKAGE}"'))
    manifest = project / 'android/app/src/main/AndroidManifest.xml'
    manifest.write_text(manifest.read_text().replace(
        'android:name=".MainActivity"',
        'android:name="com.openplayx.openplayx_media_example.MainActivity"'))

    repaired = out / 'hdr10plus-pq.mp4'
    repair_command = ['ffmpeg', '-v', 'error', '-i', str(pack / catalog['samples'][1]['path']),
                      '-map', '0', '-c', 'copy', '-bsf:v',
                      'hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9',
                      str(repaired)]
    subprocess.run(repair_command, check=True, timeout=60)
    source_samples = [dict(id=s['id'], path=str(pack / s['path'])) for s in catalog['samples']]
    source_samples += [dict(id='hdr10plus-pq', path=str(repaired)),
                       dict(id='sdr-control', path=str(pack / 'fixtures/common/baseline.mp4'))]
    sources = []
    for sample in source_samples:
        path = Path(sample['path'])
        probe = subprocess.run(['ffprobe', '-v', 'error', '-select_streams', 'v:0',
                                '-show_streams', '-show_format', '-show_frames',
                                '-read_intervals', '%+1', '-of', 'json', str(path)],
                               capture_output=True, text=True, check=True, timeout=60)
        sources.append(dict(**sample, sha256=ledger.digest(path), probe=json.loads(probe.stdout)))
    ledger.write(out / 'source-identities.json', dict(samples=sources, repair_command=repair_command))
    for repository in ('package-media', 'package-libvlc', 'openplayx'):
        repo = ledger.ROOT.parent / repository
        commit = subprocess.run(['git', '-C', str(repo), 'rev-parse', 'HEAD'],
                                check=True, capture_output=True, text=True).stdout.strip()
        status = subprocess.run(['git', '-C', str(repo), 'status', '--porcelain'],
                                check=True, capture_output=True, text=True).stdout
        ledger.write(out / f'{repository}-revision.json', dict(commit=commit, dirty=bool(status)))
    copied = set()
    device_report = f'/data/user/0/{PACKAGE}/cache/hdr-audit'
    started = time.time()
    with AndroidMaterials(args.device) as transport:
        samples = [dict(id=s['id'], path=transport.url(Path(s['path'])), capture_seconds=8)
                   for s in source_samples]
        encoded = base64.b64encode(json.dumps(samples).encode()).decode()
        command = [shutil.which('flutter') or 'flutter', 'test',
                   'integration_test/hdr_output_audit_test.dart', '-d', args.device,
                   '--no-uninstall', f'--dart-define=OPX_HDR_SAMPLES_B64={encoded}',
                   f'--dart-define=OPX_HDR_REPORT={device_report}']
        with (out / 'flutter.log').open('w') as log:
            process = subprocess.Popen(command, cwd=project, stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT, text=True, bufsize=1)
            for line in process.stdout:
                log.write(line)
                log.flush()
                print(line, end='', flush=True)
                match = re.search(r'HDR_CAPTURE ([a-zA-Z0-9_.-]+)', line)
                if match and match[1] not in copied:
                    key = match[1]
                    copied.add(key)
                    for name, command in {
                        'display': ('shell', 'dumpsys', 'display'),
                        'surface': ('shell', 'dumpsys', 'SurfaceFlinger'),
                    }.items():
                        (out / f'{key}-{name}.txt').write_text(adb(*command))
                    (out / f'{key}-screen.png').write_bytes(adb('exec-out', 'screencap', '-p', binary=True))
            code = process.wait()
    runtime = out / 'runtime'
    runtime.mkdir()
    for name in adb('shell', 'run-as', PACKAGE, 'ls', device_report).splitlines():
        if re.fullmatch(r'[a-zA-Z0-9_.-]+', name):
            (runtime / name).write_bytes(adb('exec-out', 'run-as', PACKAGE,
                                           'cat', f'{device_report}/{name}', binary=True))
    pid = adb('shell', 'pidof', PACKAGE).strip()
    if pid.isdigit():
        (out / 'app-logcat.txt').write_text(adb('logcat', '-d', '--pid', pid, '-v', 'threadtime'))
    apk = project / 'build/app/outputs/flutter-apk/app-debug.apk'
    ledger.write(out / 'execution.json', dict(
        exit_code=code, duration_seconds=time.time() - started,
        device=args.device, package=PACKAGE,
        apk_sha256=ledger.digest(apk) if apk.is_file() else None,
        captured_samples=sorted(copied),
        scope='Debug integration host, default router; no optical luminance certification'))
    shutil.copyfile(project / 'pubspec.lock', out / 'pubspec.lock')
    return code


if __name__ == '__main__':
    raise SystemExit(main())
