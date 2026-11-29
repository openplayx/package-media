"""Verify generated embedded subtitles retain the video's time origin."""
import json
import pathlib
import shutil
import subprocess
import tempfile
import unittest

from generate_subtitle_sync_assets import generate_embedded_case, generate_video_asset, hdr10_signal_valid, write_pgs_sup


@unittest.skipUnless(shutil.which('ffmpeg') and shutil.which('ffprobe'), 'requires FFmpeg')
class EmbeddedTimestampTest(unittest.TestCase):
    def packets(self, path, stream):
        raw = subprocess.check_output([
            'ffprobe', '-v', 'error', '-select_streams', stream, '-show_packets',
            '-show_entries', 'packet=pts_time', '-of', 'json', str(path),
        ], text=True)
        return [float(p['pts_time']) for p in json.loads(raw)['packets']]

    def mux(self, directory, *, offset=0, bitmap=False, transport=False):
        source = directory / ('source.ts' if transport else 'source.mp4')
        subprocess.run([
            'ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i',
            'color=size=320x180:rate=25:duration=15', '-c:v', 'libx264',
            '-preset', 'ultrafast', '-output_ts_offset', str(offset), str(source),
        ], check=True, capture_output=True)
        (directory / 'sub-srt-utf8.srt').write_text(
            '1\n00:00:01,000 --> 00:00:02,000\nfirst cue\n', encoding='utf-8')
        write_pgs_sup(directory / 'sub-edge-long-cue-pgs.sup', [(2000, 12000, 'long cue')])
        write_pgs_sup(directory / 'sub-pgs.sup', [(1000, 2000, 'first cue'), (3000, 4000, 'second cue')])
        case = {
            'id': 'case', 'video_id': 'video',
            'embedded_codecs': ['dvb_subtitle' if transport else 'hdmv_pgs_subtitle' if bitmap else 'subrip'],
            'content_pattern': 'long_cue_2s_to_12s' if bitmap else 'standard',
        }
        video = {'ext': 'ts' if transport else 'mkv', 'duration_sec': 15, 'audio_codec': None,
                 'timestamp_features': ['start_time_5s'] if offset else []}
        result = generate_embedded_case(case, {'video': str(source)}, directory,
                                        directory / 'muxed', {'video': video}, False)
        self.assertEqual(result['status'], 'ok', result)
        return pathlib.Path(result['path'])

    def test_long_bitmap_cue_keeps_initial_two_second_gap(self):
        with tempfile.TemporaryDirectory() as name:
            path = self.mux(pathlib.Path(name), bitmap=True)
            self.assertEqual(self.packets(path, 's'), [2.0, 12.0])

    def test_nonzero_video_and_subtitle_share_one_origin(self):
        with tempfile.TemporaryDirectory() as name:
            path = self.mux(pathlib.Path(name), offset=5)
            self.assertAlmostEqual(self.packets(path, 's')[0] - self.packets(path, 'v')[0], 1, places=3)

    def test_transport_muxer_lead_in_is_included_in_subtitle_origin(self):
        with tempfile.TemporaryDirectory() as name:
            path = self.mux(pathlib.Path(name), transport=True)
            self.assertAlmostEqual(self.packets(path, 's')[0] - self.packets(path, 'v')[0], 1, places=3)

    def test_dvb_encoder_preserves_each_cue_and_clear_time(self):
        from generate_subtitle_sync_assets import run_cmd
        with tempfile.TemporaryDirectory() as name:
            directory = pathlib.Path(name)
            source = directory / 'cues.sup'
            write_pgs_sup(source, [(1000, 2000, 'a'), (3000, 4000, 'b'), (5000, 6000, 'c')])
            output = directory / 'cues.ts'
            result = run_cmd(['ffmpeg', '-v', 'error', '-y', '-copyts', '-fix_sub_duration',
                '-i', str(source), '-c:s', 'dvbsub', '-f', 'mpegts', str(output)])
            self.assertEqual(result.returncode, 0, result.stderr)
            times = self.packets(output, 's')
            self.assertEqual([round(t - times[0], 3) for t in times], [0, 1, 2, 3, 4, 5])

    def test_hdr_fixture_contains_real_pq_and_bt2020_vui(self):
        manifest = json.loads((pathlib.Path(__file__).parents[1] / 'formats/subtitle-sync-tests.json').read_text())
        video = next(v for v in manifest['videos'] if v['id'] == 'v-edge-4k60-hevc-10bit-hdr10')
        with tempfile.TemporaryDirectory() as name:
            result = generate_video_asset({**video, 'size': '320x180', 'duration_sec': 2}, pathlib.Path(name), False)
            self.assertEqual(result['status'], 'ok', result)
            self.assertTrue(hdr10_signal_valid(pathlib.Path(result['path'])))


if __name__ == '__main__':
    unittest.main()
