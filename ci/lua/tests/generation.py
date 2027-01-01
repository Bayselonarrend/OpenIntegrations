"""Exercise the source view used for BuildHash in a disposable repository."""
from contextlib import chdir
import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("generator", "ci/lua/generate.py")
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)


class Generation(unittest.TestCase):
    def test_services_reject_foreign_receipt_and_non_binary_tree(self):
        with tempfile.TemporaryDirectory() as root, chdir(root), \
                patch.dict(gen.os.environ, CI_PIPELINE_ID="7", CANDIDATE_REVISION="a"*40), \
                patch.object(gen, "git") as git, patch("subprocess.run") as run:
            out = Path("big-floppa-out")
            out.mkdir()
            for pipeline, source in (("8", "a"), ("7", "b"), ("7", "a")):
                (out / "generated.id").write_text(f"{pipeline} {source*40} {'c'*40} base result")
                if pipeline != "7" or source != "a":
                    with self.assertRaisesRegex(RuntimeError, "receipt"):
                        gen.check_services("d"*40, {})
                    git.assert_not_called()
            git.return_value = "src/ru/OInt/module.os"
            with self.assertRaisesRegex(RuntimeError, "addins"):
                gen.check_services("d"*40, {})
            run.assert_not_called()

    def test_cli_requires_commit_and_matching_languages(self):
        rev = "b" * 40
        with tempfile.TemporaryDirectory() as root, chdir(root), \
                patch.dict(gen.os.environ, OPI_REVISION=rev, PRIVATE_TOKEN="hidden", HOME=root, LANG="C"), \
                patch.object(gen, "functional_checkout", return_value=("alpaca/1", "a"*40, "c"*40)), \
                patch.object(gen, "git") as git, patch.object(gen, "check_services"), patch("subprocess.run") as run:
            receipt = Path("generated.env")
            receipt.write_text("OPI_REVISION=" + "d"*40)
            with self.assertRaisesRegex(RuntimeError, "receipt"):
                gen.check_cli()
            git.assert_not_called()
            receipt.write_text("OPI_REVISION=" + rev)
            git.return_value = "e"*40
            with self.assertRaisesRegex(RuntimeError, "advanced"):
                gen.check_cli()
            git.return_value = rev
            for name in ("service/last_build_hash.txt", "src/ru/cli/.versionhash", "src/en/cli/.versionhash"):
                path = Path(name)
                path.parent.mkdir(parents=True)
                path.write_bytes(b"A"*64)
            path.write_bytes(b"B"*64)
            with self.assertRaisesRegex(RuntimeError, "BuildHash"):
                gen.check_cli()
            run.assert_not_called()
            path.write_bytes(b"A"*64)
            gen.check_cli()
            self.assertEqual(run.call_args.args[0][-2:], ["--parallel", "8"])
            self.assertNotIn("PRIVATE_TOKEN", run.call_args.kwargs["env"])

    def test_hash_order_and_markers(self):
        with tempfile.TemporaryDirectory() as tmp, chdir(tmp):
            payload = bytearray()
            for lang in ("ru", "en"):
                root = Path("src", lang)
                root.mkdir(parents=True)
                for filename in ("Я.os", "z.os", "A.os"):
                    (root / filename).write_bytes(b"xyz")
                for filename in ("A.os", "z.os", "Я.os"):
                    payload.extend(f"{lang}/{filename}\r3\nxyz".encode())
            expected = hashlib.sha256(payload).hexdigest().upper()
            for marker in ("service/last_build_hash.txt", "ci/installer_set/share/oint/.versionhash"):
                path = Path(marker)
                path.parent.mkdir(parents=True)
                path.write_bytes(expected.encode())
            for lang in ("ru", "en"):
                for folder in ("OInt", "cli"):
                    path = Path("src", lang, folder, ".versionhash")
                    path.parent.mkdir()
                    path.write_bytes(expected.encode())
                for name in ("OInt/OPI_BuildHash.os", "BSL/OPI_BuildHash/Module.bsl"):
                    module = Path("src", lang, name)
                    module.parent.mkdir(parents=True, exist_ok=True)
                    module.write_text(f'    LastBuildHash = "{expected}";')
            gen.verify_source_hash(expected)
            metadata = Path("src/ru/BSL/OPI_BuildHash/OPI_BuildHash.mdo")
            metadata.write_bytes(b"\xef\xbb\xbf<module/>\r\n")
            before = gen.source_hash()
            metadata.write_bytes(b"<module/>\n")
            with self.assertRaisesRegex(RuntimeError, "inputs changed"):
                gen.verify_source_hash(before)
            metadata.unlink()
            module.write_text('LastBuildHash = "stale";')
            with self.assertRaisesRegex(RuntimeError, "BuildHash mismatch"):
                gen.verify_source_hash()
            path.write_bytes(b"stale")
            self.assertEqual(gen.source_hash(), expected)
            with self.assertRaisesRegex(RuntimeError, "versionhash"):
                gen.verify_source_hash()
            (root / "A.os").rename(root / "B.os")
            self.assertNotEqual(gen.source_hash(), expected)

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
            before = gen.source_hash()
            (folder / "OInt/addins/OPI_Demo.zip").write_bytes(binary + b"!")
            self.assertNotEqual(gen.source_hash(), before)
            self.assertEqual(len(gen.git("ls-files", "src").splitlines()), 2)
            Path(".gitignore").write_text("")
            with self.assertRaisesRegex(RuntimeError, "binaries must be ignored"):
                gen.install_candidates(native)


if __name__ == "__main__":
    unittest.main()
