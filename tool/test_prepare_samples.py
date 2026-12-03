import pathlib
import tempfile
import unittest

from prepare_samples import copy_pack


class PackCacheTest(unittest.TestCase):
    def test_same_size_fixture_replacement_invalidates_cached_bytes(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            pack = root / 'pack'
            source = pack / 'fixtures/audio/tone.uni'
            source.parent.mkdir(parents=True)
            source.write_bytes(b'old fixture')
            cached = copy_pack(pack, root / 'cache') / 'fixtures/audio/tone.uni'
            self.assertEqual(cached.read_bytes(), b'old fixture')
            source.write_bytes(b'new fixture')
            copy_pack(pack, root / 'cache')
            self.assertEqual(cached.read_bytes(), b'new fixture')


if __name__ == '__main__':
    unittest.main()
