"""Run with python3 -B ci/lua/tests/native_inputs.py (Python >= 3.11)."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
import zipfile


spec = importlib.util.spec_from_file_location("native", Path(__file__).resolve().parents[1] / "native_inputs.py")
n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(n)


class NativeInputs(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(work.name)
        n.git("init", "-q")
        n.git("config", "user.name", "test")
        n.git("config", "user.email", "test@example.invalid")
        for crate, dep in [("tar", "../commons/one"), ("commons/one", "../two"),
                           ("commons/two", None), ("other", None)]:
            path = Path("src/addins", crate)
            path.mkdir(parents=True)
            (path / "Cargo.toml").write_text('[dependencies]\ndep={path="' + dep + '"}' if dep else "")
        self.base = self.commit("source")

    def commit(self, title):
        n.git("add", "-f", ".")
        n.git("commit", "-qm", title)
        return n.git("rev-parse", "HEAD")

    def test_partial_publication_and_transitive_dependency(self):
        Path("a.zip").write_text("one")
        self.commit("addins: publish " + self.base)
        Path("b.zip").write_text("two")
        self.commit("addins: publish MongoDB from " + self.base)
        for name in ("a.zip", "b.zip"):
            self.assertEqual(n.publication("HEAD", name), self.base)
        self.assertIsNone(n.publication("HEAD", "unknown.zip"))
        dirs = n.inputs("tar")
        Path("src/addins/other/lib.rs").touch()
        self.assertFalse(n.changed(self.base, self.commit("unrelated"), dirs))
        Path("src/addins/commons/two/lib.rs").touch()
        self.assertTrue(n.changed(self.base, self.commit("transitive"), dirs))
        self.assertTrue(n.changed(None, self.base, dirs))

    def test_reuse_english_bundles(self):
        Path("src/addins/sqlite").mkdir()
        Path("src/addins/sqlite/Cargo.toml").touch()
        source = self.commit("sqlite")
        folder = Path("src/en/OInt/addins")
        folder.mkdir(parents=True)
        for name in ("SQLite", "Tar"):
            (folder / ("OPI_" + name + ".zip")).write_bytes(b"published")
        published = self.commit("addins: publish " + source)
        n.REPORT.parent.mkdir()
        n.select(published, published, "en", "Tar")
        bundles = json.loads(n.REPORT.read_text())["bundles"]
        self.assertEqual(set(bundles), {"OPI_SQLite.zip", "OPI_Tar.zip"})
        self.assertFalse(any(info["rebuilt"] for info in bundles.values()))

    def test_package_substitution(self):
        n.REPORT.parent.mkdir()
        n.REPORT.with_name("source").write_text("42 abc ru")
        n.REPORT.with_name("addins").write_text("def")
        n.REPORT.write_text(json.dumps(dict(source="abc", addins="def",
            bundles={"a.zip": {"sha256": hashlib.sha256(b"correct").hexdigest()}})))
        def pack(content):
            with zipfile.ZipFile("content.zip", "w") as inner:
                inner.writestr("addins/a.zip", content)
            with zipfile.ZipFile("output.ospx", "w") as outer:
                outer.write("content.zip")
        pack(b"correct")
        n.verify("output.ospx")
        pack(b"stale")
        with self.assertRaises(ValueError):
            n.verify("output.ospx")


if __name__ == "__main__":
    unittest.main()
