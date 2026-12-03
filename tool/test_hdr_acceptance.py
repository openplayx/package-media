import copy
import json
from pathlib import Path
import tempfile
import unittest

import hdr_acceptance as hdr


class AcceptanceGateTest(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads(hdr.CATALOG.read_text())
        self.data = dict(schema_version=1, catalog_sha256=hdr.digest(hdr.CATALOG),
                         samples=copy.deepcopy(self.catalog['samples']), records=[])
        for s in self.data['samples']:
            s['available'] = True
        for p in hdr.PLATFORMS:
            for s in self.data['samples']:
                for m in hdr.MODES:
                    self.data['records'].append(dict(
                        platform=p, sample=s['id'], mode=m, conclusion='unverified',
                        reason='not tested', context={}, checks={
                            k: dict(status='unverified', note='', evidence=[])
                            for k in hdr.CHECKS}))
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)

    def errors(self):
        return hdr.validate(self.data, self.base, self.catalog)

    def test_unverified_is_valid_but_not_positive_evidence(self):
        self.assertEqual(self.errors(), [])
        self.data['records'][0]['conclusion'] = 'supported'
        self.assertTrue(self.errors())

    def test_missing_and_duplicate_rows_rejected(self):
        self.data['records'].pop()
        self.assertTrue(self.errors())
        self.data['records'].append(self.data['records'][0])
        self.assertTrue(self.errors())

    def test_changed_fixture_identity_rejected(self):
        self.data['samples'][0]['sha256'] = '0' * 64
        self.assertTrue(self.errors())

    def test_missing_and_tampered_artifacts_rejected(self):
        row = self.data['records'][4]  # DV P5 / macOS HDR
        row['context'] = {k: 'recorded' for k in hdr.CONTEXT}
        row['context'].update(app_commit='a'*40, package_sha256='b'*64,
                              app_dirty=False, physical_device=True)
        artifact = self.base / 'panel-observation.txt'
        artifact.write_text('HDR mode did not activate on this physical display')
        row['conclusion'] = 'unsupported'
        row['checks']['hdr_trigger'] = dict(status='unsupported', note='observed',
            evidence=[dict(path=artifact.name, sha256=hdr.digest(artifact))])
        self.assertEqual(self.errors(), [])
        artifact.write_text('changed')
        self.assertTrue(self.errors())
        artifact.unlink()
        self.assertTrue(self.errors())

    def test_decode_alone_cannot_establish_hdr_or_sdr_support(self):
        row = self.data['records'][4]
        row['conclusion'] = 'supported'
        row['checks']['decode']['status'] = 'supported'
        self.assertTrue(any('required checks' in e for e in self.errors()))

    def test_simulator_cannot_establish_physical_acceptance(self):
        row = self.data['records'][4]
        row['checks']['parse']['status'] = 'supported'
        row['context'] = {k: 'recorded' for k in hdr.CONTEXT}
        row['context']['physical_device'] = False
        self.assertTrue(any('physical-device' in e for e in self.errors()))

    def test_malformed_hdr10plus_cannot_establish_non_support(self):
        row = self.data['records'][2]
        row['conclusion'] = 'unsupported'
        row['checks']['decode']['status'] = 'unsupported'
        self.assertTrue(any('negative control' in e for e in self.errors()))


if __name__ == '__main__':
    unittest.main()
