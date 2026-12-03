import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import subprocess
import sys

import audio_acceptance as ledger


class EvidenceGateTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        sources = json.loads(ledger.CATALOG.read_text())['samples']
        self.data = dict(schema_version=1, catalog_sha256=ledger.digest(ledger.CATALOG),
                         samples=[dict(s, available=True) for s in sources], records=[])
        for platform in ledger.PLATFORMS:
            for sample in sources:
                for mode in ledger.SCENARIOS:
                    self.data['records'].append(dict(platform=platform, sample=sample['id'],
                        scenario=mode, status='unverified', reason='No receiver',
                        checks={k: 'unverified' for k in ledger.CHECKS}, evidence=[]))

    def test_unverified_is_structurally_valid(self):
        self.assertEqual([], ledger.validate(self.data, self.base))

    def test_empty_and_duplicate_execution_rejected(self):
        for records in ([], [self.data['records'][0]] * 72):
            data = dict(self.data, records=records)
            self.assertTrue(ledger.validate(data, self.base))

    def test_sample_identity_cannot_be_relabelled(self):
        self.data['samples'][0]['channels'] = 8
        self.assertTrue(ledger.validate(self.data, self.base))

    def test_decoder_success_cannot_establish_output_support(self):
        row = self.data['records'][0]
        row['status'] = 'supported'
        errors = ledger.validate(self.data, self.base)
        self.assertTrue(any('physical device' in e for e in errors))
        self.assertTrue(any('qualification' in e for e in errors))
        self.assertTrue(any('incomplete acceptance' in e for e in errors))

    def test_evidence_tampering_and_path_escape_rejected(self):
        row = self.data['records'][0]
        row['checks']['audible'] = 'unsupported'
        evidence = self.base / 'observation.txt'
        evidence.write_text('observation')
        for path, sha in [('observation.txt', '0' * 64), ('../outside', '0' * 64)]:
            row['evidence'] = [dict(path=path, sha256=sha)]
            self.assertTrue(any('hash mismatch' in e for e in ledger.validate(self.data, self.base)))

    def test_missing_hardware_is_not_observed_unsupported(self):
        self.data['records'][0]['status'] = 'unsupported'
        self.assertTrue(any('observed failed check' in e for e in ledger.validate(self.data, self.base)))

    def test_cli_fails_closed_for_valid_but_unverified_matrix(self):
        ledger.write(self.base / 'acceptance.json', self.data)
        process = subprocess.run([sys.executable, str(Path(ledger.__file__)), 'check',
                                  '--run', str(self.base)], capture_output=True, text=True)
        self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
        self.assertFalse(json.loads(process.stdout)['acceptance_complete'])

    def test_bitstream_and_spatial_require_receiver_evidence(self):
        catalog = self.base / 'catalog.json'
        samples = [{k: v for k, v in s.items() if k not in ('qualification_blocker', 'available')}
                   for s in self.data['samples']]
        ledger.write(catalog, dict(samples=samples))
        self.data['samples'] = [dict(s, available=True) for s in samples]
        self.data['catalog_sha256'] = ledger.digest(catalog)
        row = next(r for r in self.data['records'] if r['scenario'] == 'hdmi_spatial')
        row.update(status='supported', context={k: 'observed' for k in ledger.CONTEXT},
                   checks={k: 'supported' for k in ledger.CHECKS})
        row['context'].update(physical_device=True, app_commit='a' * 40, package_sha256='b' * 64)
        evidence = self.base / 'receiver-observation.txt'
        evidence.write_text('Synthetic unit-test observation, not actual acceptance evidence')
        row['evidence'] = [dict(path=evidence.name, sha256=ledger.digest(evidence))]
        with patch.object(ledger, 'CATALOG', catalog):
            self.assertEqual([], ledger.validate(self.data, self.base))
            row['checks']['spatial_metadata'] = 'unverified'
            self.assertTrue(any('incomplete acceptance' in e for e in ledger.validate(self.data, self.base)))


if __name__ == '__main__':
    unittest.main()
