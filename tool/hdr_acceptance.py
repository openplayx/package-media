#!/usr/bin/env python3
"""Offline ALL-28 evidence ledger. Never infers display support from decoding."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / 'formats/hdr-samples.json'
PLATFORMS = ('macos', 'ios', 'tvos', 'android')
MODES = ('hdr', 'sdr_fallback')
CHECKS = ('parse', 'decode', 'hdr_trigger', 'color_brightness', 'hardware_decode',
          'performance', 'screenshot', 'sdr_fallback')
CONTEXT = ('app_commit', 'app_dirty', 'package_sha256', 'dependency_manifest',
           'backend_version', 'os', 'device', 'display', 'connection', 'tested_at',
           'tester', 'physical_device')
STATUSES = ('supported', 'unsupported', 'unverified')


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def write(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')


def initialize(out, pack, catalog):
    # Refuse reuse: a fresh run must not inherit old positive evidence.
    out.mkdir(parents=True, exist_ok=False)
    samples = []
    for source in catalog['samples']:
        sample = dict(source)
        path = pack / source['path']
        sample.update(available=False, probe=None, error=None)
        try:
            if digest(path) != source['sha256']:
                raise ValueError('SHA-256 mismatch')
            probe = subprocess.run(
                ['ffprobe', '-v', 'error', '-show_streams', '-show_format',
                 '-select_streams', 'v:0', '-read_intervals', '%+1',
                 '-show_frames', '-of', 'json', str(path)],
                check=True, capture_output=True, text=True, timeout=60)
            sample.update(available=True, probe=json.loads(probe.stdout))
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            sample['error'] = str(error)
        samples.append(sample)
    records = []
    for platform in PLATFORMS:
        for sample in samples:
            for mode in MODES:
                records.append(dict(
                    platform=platform, sample=sample['id'], mode=mode,
                    conclusion='unverified',
                    reason='Awaiting installed-app physical-device acceptance',
                    context={key: None for key in CONTEXT},
                    checks={key: dict(status='unverified', note='', evidence=[])
                            for key in CHECKS}))
    write(out / 'acceptance.json', dict(schema_version=1,
          catalog_sha256=digest(CATALOG), samples=samples, records=records))
    write(out / 'audit-samples.json', [dict(id=s['id'], path=str((pack / s['path']).resolve()))
                                     for s in samples if s['available']])


def validate(data, base, catalog):
    errors = []
    expected_samples = {s['id']: s for s in catalog['samples']}
    samples = {s['id']: s for s in data['samples']}
    if data.get('schema_version') != 1 or data.get('catalog_sha256') != digest(CATALOG):
        errors.append('schema/catalog changed; initialize a new run')
    if len(samples) != len(data['samples']) or samples.keys() != expected_samples.keys():
        errors.append('missing, duplicate or unexpected samples')
    for key, original in expected_samples.items():
        if any(samples.get(key, {}).get(k) != v for k, v in original.items()):
            errors.append(f'{key}: pinned identity/source/qualification changed')
    expected = {(p, s, m) for p in PLATFORMS for s in expected_samples for m in MODES}
    seen = set()
    for row in data['records']:
        key = (row['platform'], row['sample'], row['mode'])
        label = '/'.join(key)
        if key in seen or key not in expected:
            errors.append(f'{label}: duplicate/unexpected record')
        seen.add(key)
        conclusion = row.get('conclusion')
        if conclusion not in STATUSES or not row.get('reason', '').strip():
            errors.append(f'{label}: invalid conclusion or missing reason')
        checks = row.get('checks', {})
        if set(checks) != set(CHECKS):
            errors.append(f'{label}: incomplete checks')
        for name, check in checks.items():
            status = check.get('status')
            if status not in STATUSES:
                errors.append(f'{label}/{name}: invalid status')
            if status == 'unverified':
                continue
            if not check.get('note', '').strip() or not check.get('evidence'):
                errors.append(f'{label}/{name}: observation and evidence required')
            for artifact in check.get('evidence', []):
                try:
                    path = (base / artifact['path']).resolve()
                    if not path.is_relative_to(base.resolve()):
                        raise ValueError('evidence must be inside run directory')
                    if digest(path) != artifact['sha256']:
                        raise ValueError('evidence SHA-256 mismatch')
                except (OSError, KeyError, ValueError) as error:
                    errors.append(f'{label}/{name}: {error}')
        observed = any(c.get('status') != 'unverified' for c in checks.values())
        if observed or conclusion != 'unverified':
            context = row.get('context', {})
            if any(context.get(k) is None or context.get(k) == '' for k in CONTEXT):
                errors.append(f'{label}: missing version/device context')
            if context.get('physical_device') is not True:
                errors.append(f'{label}: physical-device evidence required')
            for field in ('app_commit', 'package_sha256'):
                value = str(context.get(field, ''))
                length = 40 if field == 'app_commit' else 64
                if len(value) != length or any(c not in '0123456789abcdef' for c in value):
                    errors.append(f'{label}: invalid {field}')
            if samples.get(row['sample'], {}).get('available') is not True:
                errors.append(f'{label}: unverified source bytes')
        required = ('parse', 'decode', 'color_brightness', 'performance', 'screenshot',
                    'hdr_trigger' if row['mode'] == 'hdr' else 'sdr_fallback')
        if conclusion == 'supported':
            if samples.get(row['sample'], {}).get('qualification_blocker'):
                errors.append(f'{label}: fixture qualification blocker')
            if any(checks.get(k, {}).get('status') != 'supported' for k in required):
                errors.append(f'{label}: required checks are not supported')
        if conclusion == 'unsupported' and not any(
                checks.get(k, {}).get('status') == 'unsupported' for k in required):
            errors.append(f'{label}: unsupported requires an observed failed acceptance check')
        if conclusion == 'unsupported' and row['sample'] == 'hdr10plus':
            errors.append(f'{label}: malformed negative control cannot establish format non-support')
    if seen != expected:
        errors.append('incomplete cross-platform/profile/output-mode coverage')
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('init', 'check'))
    parser.add_argument('--run', required=True, type=Path)
    parser.add_argument('--pack', type=Path, default=ROOT.parent / 'test-materials/playback')
    args = parser.parse_args()
    catalog = json.loads(CATALOG.read_text())
    if args.action == 'init':
        initialize(args.run, args.pack.resolve(), catalog)
    data = json.loads((args.run / 'acceptance.json').read_text())
    errors = validate(data, args.run, catalog)
    lines = ['# ALL-28 HDR 验收矩阵', '',
             'supported=支持；unsupported=不支持；unverified=未验证。', '',
             '解析/解码或 EDR 配置不代表真实 HDR 输出；截图不证明面板亮度。', '',
             '| 平台 | 素材 | 输出场景 | 结论 | 原因 |',
             '|---|---|---|---|---|']
    for row in data['records']:
        values = [row[k] for k in ('platform', 'sample', 'mode', 'conclusion', 'reason')]
        lines.append('| ' + ' | '.join(str(v).replace('|', '\\|').replace('\n', ' ')
                                      for v in values) + ' |')
    complete = not errors and all(r['conclusion'] != 'unverified' for r in data['records'])
    lines += ['', f'验收完成：{"是" if complete else "否"}', '', *errors]
    (args.run / 'report.md').write_text('\n'.join(lines) + '\n')
    print(json.dumps(dict(valid=not errors, acceptance_complete=complete,
                         errors=errors), ensure_ascii=False, indent=2))
    # init prepares evidence only; check fails closed on missing acceptance.
    return 2 if errors else 0 if args.action == 'init' or complete else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f'Invalid acceptance run: {error}')
        raise SystemExit(2)
