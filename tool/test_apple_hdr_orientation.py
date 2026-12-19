from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(sys.platform == 'darwin' and shutil.which('swiftc'), 'macOS Metal GPU required')
class AppleHdrOrientationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = Path(__file__).resolve().parent.parent
        cls.temp = tempfile.TemporaryDirectory(prefix='opx-metal-orientation-')
        cls.binary = Path(cls.temp.name)/'check'
        subprocess.run(['swiftc', '-parse-as-library', 'tool/test_apple_hdr_orientation.swift',
                        '-o', str(cls.binary)], cwd=cls.root, check=True, capture_output=True)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_shipping_shader_preserves_top_down_pixels(self):
        result = subprocess.run([str(self.binary)], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout+result.stderr)

    def test_original_vertical_flip_is_detected_on_gpu(self):
        source = self.root.parent/'package-media-kit-video/ios/Classes/plugin/AppleHdrOutput.swift'
        text = source.read_text()
        self.assertIn('float2(p.x, 1.0 - p.y)', text)
        mutant = Path(self.temp.name)/'original-flip.swift'
        mutant.write_text(text.replace('float2(p.x, 1.0 - p.y)', 'float2(p.x, p.y)'))
        result = subprocess.run([str(self.binary), str(mutant)], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 1, result.stdout+result.stderr)
        self.assertIn('FAIL: Metal display quadrants', result.stdout)


if __name__ == '__main__':
    unittest.main()
