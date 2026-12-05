import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class ApplyUpdateTests(unittest.TestCase):
    def test_corrupt_package_leaves_the_current_program_untouched(self):
        source = Path(__file__).resolve().parents[1] / 'res/installer/windows/apply-update.ps1'
        with tempfile.TemporaryDirectory(prefix='rustdesk2-update-') as folder:
            directory = Path(folder)
            root = directory / 'client'
            root.mkdir()
            original = root / 'RUSTDESK2.0.exe'
            original.write_bytes(b'current client')
            package = directory / 'package.zip'
            package.write_bytes(b'bad package')
            result = directory / 'result.json'
            session = directory / 'session.json'
            session.write_text(json.dumps(dict(root=str(root), exe=original.name,
                package=str(package), version='1.5.4', sha256='0' * 64,
                size=package.stat().st_size, kind='portable', oldPid=0,
                result=str(result))), encoding='utf-8')
            script = directory / 'apply-update.ps1'
            script.write_text(source.read_text(encoding='utf-8'), encoding='utf-8-sig')
            process = subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive',
                '-ExecutionPolicy', 'Bypass', '-File', str(script), '-SessionPath', str(session)],
                env={k: v for k, v in os.environ.items() if k.upper() != 'PSMODULEPATH'},
                capture_output=True, timeout=30)
            self.assertEqual(process.returncode, 1, process.stderr)
            self.assertEqual(original.read_bytes(), b'current client')
            receipt = json.loads(result.read_text(encoding='utf-8'))
            self.assertEqual(receipt['status'], 'error')
            self.assertIn('SHA-256', receipt['message'])


if __name__ == '__main__':
    unittest.main()
