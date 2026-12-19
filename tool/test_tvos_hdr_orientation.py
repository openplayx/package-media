from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(sys.platform == 'darwin' and shutil.which('swiftc'), 'macOS Metal/Core Image required')
class TvOSHdrOrientationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = Path(__file__).resolve().parent.parent
        cls.source = cls.root.parent/'package-media-kit-video/tvos/Classes/plugin/AppleHdrFrameImage.swift'
        cls.temp = tempfile.TemporaryDirectory(prefix='opx-tvos-orientation-')

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def run_probe(self, source, name):
        binary = Path(self.temp.name)/name
        subprocess.run(['swiftc', '-parse-as-library', str(source),
                        'tool/test_tvos_hdr_orientation.swift', '-o', str(binary)],
                       cwd=self.root, check=True, capture_output=True)
        return subprocess.run([str(binary)], cwd=self.root, capture_output=True, text=True)

    def test_production_conversion_preserves_pixel_rows(self):
        result = self.run_probe(self.source, 'fixed')
        self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
        self.assertEqual(result.stdout.count('PASS tvOS pixel rows'), 8)

    def test_missing_vertical_conversion_reproduces_original_defect(self):
        original = Path(self.temp.name)/'original.swift'
        text = self.source.read_text()
        self.assertIn('.oriented(.downMirrored)', text)
        original.write_text(text.replace('.oriented(.downMirrored)', ''))
        result = self.run_probe(original, 'original')
        self.assertEqual(result.returncode, 1, result.stdout+result.stderr)
        self.assertIn('FAIL tvOS pixel rows', result.stdout)


if __name__ == '__main__':
    unittest.main()
