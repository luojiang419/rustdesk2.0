import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from xml.etree import ElementTree

import preprocess


class PreprocessTests(unittest.TestCase):
    def test_regenerating_payload_replaces_old_files_and_keeps_static_components(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "Package/Components/RustDesk.wxs"
            target.parent.mkdir(parents=True)
            target.write_text(
                '<Wix><ComponentGroup>\n'
                '<Component Id="App"><File Source="main.exe" /></Component>\n'
                '<!--$AutoComonentStart$-->\n'
                '<Component><File Source="stale.dll" /></Component>\n'
                '<!--$AutoComponentEnd$-->\n'
                '</ComponentGroup></Wix>\n',
                encoding="utf-8",
            )
            payload = root / "payload"
            payload.mkdir()
            (payload / "old.dll").write_bytes(b"old")
            with patch.object(sys, "argv", [str(root / "preprocess.py")]):
                self.assertTrue(preprocess.gen_auto_component("vntcrustdesk", payload))
                (payload / "old.dll").rename(payload / "new.dll")
                self.assertTrue(preprocess.gen_auto_component("vntcrustdesk", payload))
            sources = [node.attrib["Source"] for node in ElementTree.parse(target).iter("File")]
            self.assertEqual(sources, ["main.exe", (payload / "new.dll").as_posix()])

    def test_regenerating_variables_replaces_old_version_and_build_path(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "Package/Includes.wxi"
            target.parent.mkdir()
            target.write_text(
                '<Include>\n<!--$PreVarsStart$-->\n'
                '<?define Version="2.0.0.1" ?>\n'
                '<?define BuildDir="G:/old-build" ?>\n'
                '<!--$PreVarsEnd$-->\n</Include>\n',
                encoding="utf-8",
            )
            args = preprocess.make_parser().parse_args(
                ["--app-name", "vntcrustdesk", "--manufacturer", "VNT App"]
            )
            with patch.object(sys, "argv", [str(root / "preprocess.py")]), patch.dict(
                preprocess.__dict__,
                {"app_name": "vntcrustdesk", "g_version": "1.5.3.71"},
            ):
                self.assertTrue(preprocess.gen_pre_vars(args, root / "payload"))
                self.assertTrue(preprocess.gen_pre_vars(args, root / "payload"))
            content = target.read_text(encoding="utf-8")
            self.assertEqual(content.count('<?define Version="1.5.3.71"'), 1)
            self.assertEqual(content.count('<?define BuildDir="'), 1)
            self.assertNotIn("G:/old-build", content)
            self.assertNotIn("2.0.0.1", content)


if __name__ == "__main__":
    unittest.main()
