"""Exercise the source view used for BuildHash in a disposable repository."""
from contextlib import chdir
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("generator", "ci/lua/generate.py")
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)


class Generation(unittest.TestCase):
    def test_normalize_git_text_and_install_all_native_copies(self):
        with tempfile.TemporaryDirectory() as tmp, chdir(tmp):
            gen.git("init", "-q")
            Path(".gitattributes").write_text("*.mdo text eol=lf\n")
            Path(".gitignore").write_text("*.zip\n*.addin\n")
            native = Path("native")
            native.mkdir()
            binary = b"\x00\xff\r\npayload"
            (native / "OPI_Demo.zip").write_bytes(binary)
            for lang in ("ru", "en"):
                folder = Path("src", lang)
                folder.mkdir(parents=True)
                (folder / "sample.mdo").write_bytes(b"text\r\n")
            gen.install_candidates(native)
            with patch("shutil.copystat", side_effect=PermissionError("Runner helper owns checkout")):
                gen.canonical_sources()
                with patch("shutil.copyfile", side_effect=AssertionError("rewrote unchanged file")):
                    gen.canonical_sources()
            for lang in ("ru", "en"):
                folder = Path("src", lang)
                self.assertEqual((folder / "sample.mdo").read_bytes(), b"text\n")
                for relative in ("OInt/addins/OPI_Demo.zip",
                                 "BSL/OpenIntegrations/src/CommonTemplates/OPI_Demo/Template.addin"):
                    self.assertEqual((folder / relative).read_bytes(), binary)
            self.assertEqual(len(gen.git("ls-files", "src").splitlines()), 2)
            Path(".gitignore").write_text("")
            with self.assertRaisesRegex(RuntimeError, "binaries must be ignored"):
                gen.install_candidates(native)


if __name__ == "__main__":
    unittest.main()
