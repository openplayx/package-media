#!/usr/bin/env python3
"""ALL-29 offline evidence ledger; decoding never establishes HDMI passthrough."""
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / 'formats/audio-samples.json'
PLATFORMS = ('macos', 'tvos', 'android_tv')
SCENARIOS = ('speaker_pcm', 'bluetooth_pcm', 'hdmi_pcm',
             'hdmi_multichannel', 'hdmi_bitstream', 'hdmi_spatial')
CHECKS = ('decode', 'audible', 'channel_mapping', 'av_sync', 'track_switch',
          'invalid_input', 'receiver_format', 'spatial_metadata')
CONTEXT = ('app_commit', 'package_sha256', 'backend_version', 'os', 'device',
           'output_device', 'connection', 'receiver_recognition', 'output_channels',
           'degradation', 'dependency_manifest', 'tested_at', 'tester', 'physical_device')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')


def initialize(out, pack):
    catalog = json.loads(CATALOG.read_text())
    out.mkdir(parents=True, exist_ok=False)
    samples = []
    for source in catalog['samples']:
        sample = dict(source, available=False)
        try:
            path = pack / source['path']
            if digest(path) != source['sha256']:
                raise ValueError('sample SHA-256 mismatch')
            command = ['ffprobe', '-v', 'error', '-select_streams', 'a:0',
                       '-show_streams', '-show_format', '-of', 'json', str(path)]
            result = subprocess.run(command, check=True, capture_output=True,
                                    text=True, timeout=30)
            probe = json.loads(result.stdout)
            stream = probe['streams'][0]
            if (stream['codec_name'], stream['channels']) != (source['codec'], source['channels']):
                raise ValueError('sample codec/channel identity mismatch')
            sample.update(available=True, probe=probe)
        except (OSError, ValueError, KeyError, IndexError, subprocess.SubprocessError) as error:
            sample['error'] = str(error)
        samples.append(sample)
    records = [dict(platform=p, sample=s['id'], scenario=m, status='unverified',
                    reason='Physical output acceptance pending',
                    context={k: None for k in CONTEXT},
                    checks={k: 'unverified' for k in CHECKS}, evidence=[])
               for p, s, m in itertools.product(PLATFORMS, samples, SCENARIOS)]
    write(out / 'acceptance.json', dict(schema_version=1,
          catalog_sha256=digest(CATALOG), samples=samples, records=records))
    write(out / 'audit-samples.json', [dict(id=s['id'], path=str((pack / s['path']).resolve()))
                                     for s in samples if s['available']])


def validate(data, base):
    catalog = json.loads(CATALOG.read_text())
    errors = []
    if data.get('schema_version') != 1 or data.get('catalog_sha256') != digest(CATALOG):
        errors.append('schema/catalog mismatch')
    originals = {s['id']: s for s in catalog['samples']}
    samples = {s['id']: s for s in data['samples']}
    if len(samples) != len(data['samples']) or samples.keys() != originals.keys():
        errors.append('missing/duplicate/unexpected sample')
    for key, source in originals.items():
        if any(samples.get(key, {}).get(k) != v for k, v in source.items()):
            errors.append(f'{key}: pinned sample identity changed')
    expected = set(itertools.product(PLATFORMS, originals, SCENARIOS))
    seen = set()
    for row in data['records']:
        key = row['platform'], row['sample'], row['scenario']
        if key in seen or key not in expected:
            errors.append(f'{key}: duplicate/unexpected record')
        seen.add(key)
        status = row.get('status')
        if status not in ('supported', 'unsupported', 'unverified') or not row.get('reason', '').strip():
            errors.append(f'{key}: invalid status/reason')
        checks = row.get('checks', {})
        if set(checks) != set(CHECKS) or any(v not in ('supported', 'unsupported', 'unverified') for v in checks.values()):
            errors.append(f'{key}: invalid checks')
        if status == 'unverified' and all(v == 'unverified' for v in checks.values()):
            continue
        context = row.get('context', {})
        if any(context.get(k) is None or context.get(k) == '' for k in CONTEXT):
            errors.append(f'{key}: missing package/backend/device/output context')
        if context.get('physical_device') is not True:
            errors.append(f'{key}: physical device required')
        for name, length in [('app_commit', 40), ('package_sha256', 64)]:
            value = str(context.get(name, ''))
            if len(value) != length or any(c not in '0123456789abcdef' for c in value):
                errors.append(f'{key}: invalid {name}')
        if samples.get(row['sample'], {}).get('available') is not True:
            errors.append(f'{key}: source bytes not verified')
        required = set(CHECKS) - {'receiver_format', 'spatial_metadata'}
        if row['scenario'] in ('hdmi_bitstream', 'hdmi_spatial'):
            required.add('receiver_format')
        if row['scenario'] == 'hdmi_spatial':
            required.add('spatial_metadata')
        if status in ('supported', 'unsupported'):
            if originals.get(row['sample'], {}).get('qualification_blocker'):
                errors.append(f'{key}: fixture qualification blocker')
        if status == 'supported':
            if any(checks.get(k) != 'supported' for k in required):
                errors.append(f'{key}: incomplete acceptance checks')
        if status == 'unsupported' and not any(checks.get(k) == 'unsupported' for k in required):
            errors.append(f'{key}: unsupported requires an observed failed check')
        if not row.get('evidence'):
            errors.append(f'{key}: evidence required')
        for artifact in row.get('evidence', []):
            try:
                path = (base / artifact['path']).resolve()
                if not path.is_relative_to(base.resolve()) or digest(path) != artifact['sha256']:
                    raise ValueError('unsafe path or evidence hash mismatch')
            except (OSError, KeyError, ValueError) as error:
                errors.append(f'{key}: {error}')
    if seen != expected:
        errors.append('incomplete codec/platform/output matrix')
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('init', 'check'))
    parser.add_argument('--run', required=True, type=Path)
    parser.add_argument('--pack', type=Path, default=ROOT.parent / 'test-materials/playback')
    args = parser.parse_args()
    if args.action == 'init':
        initialize(args.run, args.pack.resolve())
    data = json.loads((args.run / 'acceptance.json').read_text())
    errors = validate(data, args.run)
    complete = not errors and all(r['status'] != 'unverified' for r in data['records'])
    lines = ['# ALL-29 音频输出验收', '',
             '解码、PCM 声道参数及模拟器运行不能证明功放直通或空间元数据保留。', '',
             '| 平台 | 素材 | 输出 | 状态 | 原因 |', '|---|---|---|---|---|']
    for row in data['records']:
        lines.append('| ' + ' | '.join(str(row[k]).replace('|', '\\|').replace('\n', ' ')
                     for k in ('platform', 'sample', 'scenario', 'status', 'reason')) + ' |')
    lines += ['', f'验收完成：{"是" if complete else "否"}', '', *errors]
    (args.run / 'report.md').write_text('\n'.join(lines) + '\n')
    print(json.dumps(dict(valid=not errors, acceptance_complete=complete, errors=errors), ensure_ascii=False))
    return 2 if errors else 0 if args.action == 'init' or complete else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as error:
        print(f'Invalid acceptance run: {error}')
        raise SystemExit(2)
