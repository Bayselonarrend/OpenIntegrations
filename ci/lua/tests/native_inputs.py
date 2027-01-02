"""Run with python3 -B ci/lua/tests/native_inputs.py (Python >= 3.11)."""
import hashlib
import importlib.util
import json
import os
import re
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile


spec = importlib.util.spec_from_file_location("native", Path(__file__).resolve().parents[1] / "native_inputs.py")
n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(n)


class Catalog(unittest.TestCase):
    def test_client_manifest(self):
        with tempfile.TemporaryDirectory() as folder:
            p = Path(folder) / "OPI_Demo.zip"
            for member in ["Demo.so", "../Demo.so"]:
                with zipfile.ZipFile(p, "w") as z:
                    z.writestr("MANIFEST.XML", f'<bundle name="OPI_Demo"><component os="Linux" arch="x86_64" path="{member}"/></bundle>')
                    z.writestr(member, b"tested")
                if member == "Demo.so":
                    self.assertEqual(n.client_file(p)["sha256"], hashlib.sha256(b"tested").hexdigest())
                else:
                    with self.assertRaises(ValueError):
                        n.client_file(p)

    def test_windows_client_manifest(self):
        with tempfile.TemporaryDirectory() as folder:
            p = Path(folder) / "OPI_Demo.zip"
            for member in ("Demo.dll", "../Demo.dll", "Demo.so"):
                with zipfile.ZipFile(p, "w") as z:
                    z.writestr("manifest.xml", '<bundle name="OPI_Demo">'
                               '<component os="Windows" arch="i386" path="other.dll"/>'
                               f'<component os="Windows" arch="x86_64" path="{member}"/></bundle>')
                    z.writestr("other.dll", b"not x64")
                    z.writestr(member, b"tested")
                if member == "Demo.dll":
                    self.assertEqual(n.client_file(p, "Windows"),
                                     dict(file=member, sha256=hashlib.sha256(b"tested").hexdigest()))
                else:
                    with self.assertRaises(ValueError):
                        n.client_file(p, "Windows")

    def test_repository_bundles(self):
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(Path(__file__).resolve().parents[3])
        expected = set()
        for release in Path("src/addins").glob("*/release.bat"):
            names = re.findall(r'(?im)^\s*set\s+"?LIB_NAME=OPI_(\w+)', release.read_text(encoding="utf-8"))
            self.assertTrue(names, release)
            expected.update((name, release.parent.name) for name in names)
        actual = {(name, n.VARIANT_SOURCES.get(variant, variant)) for name, variant in n.required("all")}
        self.assertEqual(actual, expected)
        for name, variant, suites in n.COMPONENTS:
            crate = n.VARIANT_SOURCES.get(variant, variant)
            with self.subTest(crate=crate):
                self.assertTrue(suites)
                self.assertIn("src/addins/" + crate, n.inputs(variant))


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

    def test_new_branch_crate(self):
        path = Path("src/addins/image/Cargo.toml")
        path.parent.mkdir()
        path.write_text("[package]")
        source = self.commit("new crate")
        n.git("checkout", "-q", self.base)
        with patch.dict(os.environ, OPI_MODE="branch_check", CANDIDATE_REVISION=source, CI_COMMIT_SHA=self.base):
            with self.assertRaises(ValueError):
                n.checkout(self.base)
            n.checkout(source)
            self.assertEqual(n.git("rev-parse", "HEAD"), self.base)
            self.assertEqual(n.git("diff", "--name-only", source, "--", "src/addins"), "")
            path.write_text("changed")
            with self.assertRaises(ValueError):
                n.select(source, source, "ru", "Core")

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

    def test_suite_selection(self):
        core = [("SQLite", "sqlite")]
        for suite, bundles in {
            "7z": [("7z", "sevenz")],
            "TCP": [("TCPServer", "tcp_server"), ("TCPClient", "tcp_client")],
            "WebSocket": [("WSServer", "ws_server"), ("WSClient", "ws_client")],
            "FTP": [("FTP", "ftp")],
            "SFTP": [("SSH", "ssh")],
            "Lua": [("Lua54", "lua54"), ("LuaJIT", "luajit")],
        }.items():
            self.assertEqual(list(n.required(suite)), core + bundles)
        self.assertEqual(list(n.required("GoogleDrive")), core + [("Cryptography", "crypto")])
        self.assertEqual(list(n.required("SQLite")), core)
        self.assertEqual(list(n.required("unrelated")), core)
        names = [name for name, crate in n.required("all")]
        self.assertEqual(len(set(names)), len(names))

    def test_generated_patch(self):
        root = Path("src/addins/ftp")
        root.mkdir()
        (root / "Cargo.toml").write_text('[patch.crates-io]\nexample={path="target/example"}')
        base = self.commit("patched crate")
        dirs = n.inputs("ftp")
        self.assertEqual(dirs, ["src/addins/ftp"])
        (root / "prepare.lua").touch()
        self.assertTrue(n.changed(base, self.commit("new preparation"), dirs))
        (root / "Cargo.toml").write_text('[patch.crates-io]\nother={path="../other"}')
        self.assertIn("src/addins/other", n.inputs("ftp"))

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
