import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


@unittest.skipUnless(shutil.which('ffmpeg') and shutil.which('ffprobe'), 'FFmpeg tools required')
class OrientationFixturesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='opx-orientation-fixtures-')
        cls.output = Path(cls.temp.name)
        spec = importlib.util.spec_from_file_location('prepare_orientation', Path(__file__).with_name('prepare_orientation.py'))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        cls.cases = module.prepare(cls.output)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def probe(self, name):
        return json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-show_streams',
                         '-of', 'json', str(self.output/f'{name}.mp4')]))['streams'][0]

    def test_all_seven_cases_and_decoded_references_exist(self):
        self.assertEqual({c['id'] for c in self.cases}, {
            'sdr-landscape', 'sdr-portrait', 'rotate-90', 'rotate-180', 'rotate-270', 'hdr10', 'hlg'})
        for case in self.cases:
            self.assertGreater((self.output/f"{case['id']}-reference.png").stat().st_size, 100)

    def test_the_landscape_case_has_sound(self):
        streams = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-show_streams',
                             '-of', 'json', str(self.output/'sdr-landscape.mp4')]))['streams']
        self.assertEqual([s['codec_type'] for s in streams], ['video', 'audio'])

    def test_container_rotation_is_real_not_an_ignored_metadata_tag(self):
        for angle in [90, 180, 270]:
            with self.subTest(angle=angle):
                stream = self.probe(f'rotate-{angle}')
                rotations = [r['rotation'] for r in stream['side_data_list'] if 'rotation' in r]
                self.assertEqual([r % 360 for r in rotations], [angle])

    def test_hdr_is_ten_bit_bt2020_with_correct_transfer(self):
        for name, transfer in [('hdr10', 'smpte2084'), ('hlg', 'arib-std-b67')]:
            with self.subTest(name=name):
                stream = self.probe(name)
                self.assertEqual(stream['pix_fmt'], 'yuv420p10le')
                self.assertEqual(stream['color_primaries'], 'bt2020')
                self.assertEqual(stream['color_transfer'], transfer)


if __name__ == '__main__':
    unittest.main()
