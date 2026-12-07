"""Ensure a partial or duplicated subtitle regression cannot report success."""
import json
import pathlib
import tempfile
import unittest

from test_subtitle_sync import rebase_index_paths, run_fingerprint, write_report


class SubtitleGateTest(unittest.TestCase):
    def report(self, records):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory)
            expected = [{'id': cid, 'subtitle_format': 'srt'} for cid in ['a', 'b']]
            passed = write_report(path, 'android', 'auto', {}, records, [], expected)
            return passed, json.loads((path / 'summary.json').read_text())

    def test_missing_case_fails_and_remains_visible_in_totals(self):
        passed, report = self.report([{'id': 'a', 'result': 'passed'}])
        self.assertFalse(passed)
        self.assertEqual(report['total'], 2)
        self.assertEqual(report['counts'], {'passed': 1, 'missing': 1})

    def test_duplicate_cannot_replace_missing_case(self):
        passed, report = self.report([{'id': 'a', 'result': 'passed'}] * 2)
        self.assertFalse(passed)
        self.assertTrue(report['errors'])

    def test_unexpected_case_fails(self):
        passed, _ = self.report([{'id': cid, 'result': 'passed'} for cid in ['a', 'b', 'c']])
        self.assertFalse(passed)

    def test_complete_results_pass(self):
        passed, report = self.report([{'id': cid, 'result': 'passed'} for cid in ['a', 'b']])
        self.assertTrue(passed)
        self.assertEqual(report['executed'], 2)

    def test_unknown_or_skipped_results_cannot_pass(self):
        for state in ['skipped', 'error', None]:
            passed, _ = self.report([{'id': 'a', 'result': 'passed'}, {'id': 'b', 'result': state}])
            self.assertFalse(passed)

    def test_resume_fingerprint_separates_device_and_operation_changes(self):
        samples = [{'id': 'a', 'operation_profiles': ['op_baseline_playback']}]
        baseline = run_fingerprint(samples, 'ios', 'auto', 'phone-a')
        self.assertNotEqual(baseline, run_fingerprint(samples, 'ios', 'auto', 'phone-b'))
        self.assertNotEqual(baseline, run_fingerprint(
            [{'id': 'a', 'operation_profiles': ['op_seek_stress']}], 'ios', 'auto', 'phone-a'))


    def test_rebase_index_paths_relocates_moved_assets_dir(self):
        with tempfile.TemporaryDirectory() as directory:
            assets_dir = pathlib.Path(directory) / 'test-materials' / 'subtitle-sync'
            video = assets_dir / 'videos' / 'v.mp4'
            video.parent.mkdir(parents=True)
            video.write_bytes(b'ok')
            index = {
                'out_dir': '/old/workspace/materials/subtitle-sync',
                'videos': {'v': {'status': 'ok', 'path': '/old/workspace/materials/subtitle-sync/videos/v.mp4'}},
                'subtitles': {'s': {'status': 'ok', 'path': '/old/workspace/materials/subtitle-sync/subtitles/s.srt'}},
            }
            rebased = rebase_index_paths(index, assets_dir)
            self.assertEqual(rebased['videos']['v']['path'], str(video.resolve()))
            self.assertEqual(
                rebased['subtitles']['s']['path'],
                str((assets_dir / 'subtitles' / 's.srt').resolve()),
            )


if __name__ == '__main__':
    unittest.main()
