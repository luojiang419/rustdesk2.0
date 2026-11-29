import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import modelscope_update as updater


class UpdateReleaseTests(unittest.TestCase):
    def test_manifest_contains_both_complete_assets_and_public_urls(self):
        with tempfile.TemporaryDirectory() as folder:
            dist = Path(folder)
            for suffix in ['.msi', '-portable.zip']:
                (dist / f'RUSTDESK2.0-1.5.4-windows-x64{suffix}').write_bytes(b'full package')
            value = updater.manifest(dist, '1.5.4', '累计更新')
            for key in ['asset', 'portable']:
                asset = value[key]
                self.assertEqual(asset['size'], 12)
                self.assertEqual(asset['sha256'], hashlib.sha256(b'full package').hexdigest())
                self.assertIn('/rustdesk2-updates/resolve/master/updates/releases/1.5.4/', asset['url'])
            self.assertEqual(value['notes'], '累计更新')

    def test_public_verification_rejects_wrong_size_and_hash(self):
        import io
        asset = dict(name='package.zip', url='https://example.test/package.zip', size=5, sha256='0' * 64)
        for body in [b'short', b'longer']:
            with patch('urllib.request.urlopen', return_value=io.BytesIO(body)):
                with self.assertRaises(ValueError):
                    updater.verify_public(asset)


if __name__ == '__main__':
    unittest.main()
