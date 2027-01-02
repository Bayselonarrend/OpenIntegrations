import io
import zipfile
import json
from pathlib import Path
import tempfile
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_guard as guard
import release_matrix
from linux_installers import verify_payload
import release_inputs as inputs


class Guard(unittest.TestCase):
    def test_installer_engine_layout(self):
        with tempfile.TemporaryDirectory() as tmp:
            app, dest = Path(tmp, "source"), Path(tmp, "installed")
            for root in (app, dest):
                for name in ("usr/bin/oint", "usr/lib/oint/bin/oscript", "usr/lib/oint/bin/oscript.cfg"):
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(b"original")
                    path.chmod(0o755)
            verify_payload(app, dest, "deb")
            engine = dest / "usr/lib/oint/bin/oscript"
            (engine.parent / "engine").mkdir()
            misplaced = engine.parent / "engine/oscript"
            engine.rename(misplaced)
            with self.assertRaisesRegex(ValueError, "missing executable"):
                verify_payload(app, dest, "deb")
            misplaced.rename(engine)
            path.write_bytes(b"wrong")
            with self.assertRaisesRegex(ValueError, "oscript.cfg"):
                verify_payload(app, dest, "rpm")

    def test_release_partition(self):
        from native_inputs import required
        items = list(required("all")) + [("New", "new")]
        for count in (1, 2, 4, 6):
            groups = inputs.partitions(items, count)
            self.assertEqual(groups, inputs.partitions(reversed(items), count))
            self.assertCountEqual([item for group in groups for item in group], items)
        def cost(group):
            return sum(inputs.COST.get(key, 150) for _, key in group)
        actual = items[:-1]
        self.assertLess(max(map(cost, inputs.partitions(actual, 4))),
                        max(cost(actual[i::4]) for i in range(4)))

    def setUp(self):
        self.config = json.loads(Path("ci/config.json").read_text(encoding="utf-8-sig"))
        self.version, self.expected = guard.catalog(self.config)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        for name in self.expected:
            (self.folder / name).write_bytes(name.encode())
        self.identity = dict(source="a"*40, build_hash="local")
        self.receipt = dict(schema=1, version=self.version, job="42", project="1", **self.identity,
                            files=guard.inventory(self.folder, self.expected),
                            bundles={"OPI_Test.zip": "b"*64}, addins="f"*40)

    def validate(self):
        guard.validate(self.receipt, self.version, self.expected, self.identity, "42", "1")

    def test_publish_requires_all_platforms(self):
        env = dict(RELEASE_JOB="42", BRANCH="main", CI_COMMIT_BRANCH="main",
                   CI_COMMIT_REF_PROTECTED="true", OPI_MODE="publish", TEST_LIBRARY="Core")
        with patch.dict(guard.os.environ, env), patch.object(release_matrix.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                release_matrix.generate("Core")
            with patch.object(release_matrix.json, "loads", return_value={"steps": [{"kind": "tests", "jobs": []}]}):
                with self.assertRaisesRegex(ValueError, "matrix"):
                    release_matrix.generate("all")
            run.assert_not_called()

    def test_windows_onec_inputs(self):
        self.receipt["native_inputs"] = dict(files=self.receipt["bundles"], jobs=["1"], tree="tree")
        def fetch(job, name, dest):
            self.assertEqual(job, "42")
            dest.write_text(json.dumps(self.receipt) if name == guard.MANIFEST else Path(name).name)
        with patch.object(guard, "fetch", fetch), patch.object(guard, "OUT", self.folder / "stage"), \
                patch.object(guard, "identity", return_value=self.identity), \
                patch.object(guard, "git", return_value="tree"), \
                patch.dict(guard.os.environ, RELEASE_JOB="42", CI_PROJECT_ID="1"):
            for suite, kind in (("1c", "cfe"), ("1cf", "cf")):
                for lang in ("ru", "en"):
                    path = guard.main("windows-onec", lang, suite)
                    self.assertEqual(self.expected[path.read_text()], {"language": lang, "kind": kind})
            with self.assertRaises(ValueError):
                guard.main("windows-onec", "ru", "os")
            for row in self.receipt["files"].values():
                row["sha256"] = "0"*64
            with self.assertRaisesRegex(ValueError, "Digest mismatch"):
                guard.main("windows-onec", "ru", "1cf")

    def test_installer_inputs(self):
        self.receipt["native_inputs"] = dict(files=self.receipt["bundles"], jobs=["1"], tree="tree")
        out = self.folder / "out"
        def download(job, name, dest):
            self.assertEqual(job, "42")
            if name == guard.MANIFEST:
                dest.write_text(json.dumps(self.receipt))
            else:
                dest.write_bytes(Path(name).name.encode())
        with patch.object(guard, "fetch", download), patch.object(guard, "OUT", out), \
                patch.object(guard, "identity", return_value=self.identity), \
                patch.object(guard, "git", return_value="tree"), \
                patch.dict(guard.os.environ, RELEASE_JOB="42", CI_PROJECT_ID="1"):
            guard.main("inno", "en")
            files = list((out / self.version).iterdir())
            self.assertEqual(len(files), 3)
            self.assertTrue(all("_en." in f.name for f in files))
            with self.assertRaises(ValueError):
                guard.main("inno", "unknown")
            self.receipt["files"][files[0].name]["sha256"] = "0"*64
            with self.assertRaises(ValueError):
                guard.main("inno", "en")

    def test_catalog(self):
        self.assertEqual(len(self.expected), 20)
        self.validate()
        name = next(iter(self.expected))
        (self.folder / name).rename(self.folder / "wrong-version")
        with self.assertRaises(ValueError):
            guard.inventory(self.folder, self.expected)

    def test_wrong_origin(self):
        for key in ("source", "project", "job", "version", "build_hash", "addins"):
            with self.subTest(key=key), patch.dict(self.receipt, {key: "wrong"}):
                with self.assertRaises(ValueError):
                    self.validate()
        self.receipt["files"].popitem()
        with self.assertRaises(ValueError):
            self.validate()

    def test_modified(self):
        name = next(iter(self.expected))
        path = self.folder / name
        path.write_bytes(b"x" * path.stat().st_size)
        with self.assertRaises(ValueError):
            guard.check(path, self.receipt["files"][name])
        for value in (b"", b"too long"):
            with self.assertRaises(ValueError):
                guard.digest(io.BytesIO(value), 2)

    def test_release_xml(self):
        path = self.folder / "xml.zip"
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("Configuration.xml", "<root/>")
            z.writestr("CommonTemplates/OPI_Test/Ext/Template.bin", b"zip")
        inputs.check_xml(path, {"OPI_Test.zip": guard.hashlib.sha256(b"zip").hexdigest()})
        with self.assertRaisesRegex(ValueError, "Wrong XML component"):
            inputs.check_xml(path, {"OPI_Test.zip": "0"*64})

    def test_release_inputs(self):
        src = Path("src/ru/BSL/OpenIntegrations/src/CommonTemplates")
        names = [p.stem + ".zip" for p in src.glob("*/*.mdo") if b"<templateType>AddIn</templateType>" in p.read_bytes()]
        self.assertTrue(names)
        root = self.folder / "inputs"
        root.mkdir()
        base = dict(source="a"*40, tree="b"*40, pipeline="8", version=self.version)
        for i in range(4):
            files = {}
            for name in names[i::4]:
                (root / name).write_bytes(name.encode())
                files[name] = guard.local(root / name)["sha256"]
            (root / f"{i}.json").write_text(json.dumps(dict(**base, files=files, job=str(i))))
        with patch.object(inputs, "ROOT", root), patch.object(inputs, "identity", return_value=base):
            self.assertEqual(len(inputs.verify()["files"]), len(names))
            with patch.dict(base, tree="x"), self.assertRaises(ValueError):
                inputs.verify()
            (root / names[0]).write_bytes(b"modified")
            with self.assertRaisesRegex(ValueError, "Modified"):
                inputs.verify()
            (root / "0.json").unlink()
            with self.assertRaisesRegex(ValueError, "Incomplete"):
                inputs.verify()

    def test_stage_release(self):
        inner = io.BytesIO()
        with zipfile.ZipFile(inner, "w") as archive:
            archive.writestr("addins/OPI_SQLite.zip", b"input")
        package = io.BytesIO()
        with zipfile.ZipFile(package, "w") as archive:
            archive.writestr("content.zip", inner.getvalue())
        self.receipt["bundles"] = {"OPI_SQLite.zip": guard.hashlib.sha256(b"input").hexdigest()}
        files = {}
        for name, row in self.receipt["files"].items():
            if row["language"] == "ru" and row["kind"] in ("oint-ospx", "cfe"):
                data = package.getvalue() if row["kind"] == "oint-ospx" else b"cfe"
                files[self.version + "/" + name] = data
                row.update(guard.digest(io.BytesIO(data)))
        def download(job, name, dest):
            self.assertEqual(job, "42")
            dest.write_bytes(files[name])
        out = self.folder / "linux-package"
        out.mkdir()
        with patch.object(guard, "fetch", download), patch.object(guard, "Path", side_effect=lambda v: out if v == "linux-package" else Path(v)), patch("builtins.print"):
            guard.stage(self.receipt, "ru", False, "Core")
            self.assertEqual(next(out.glob("*.ospx")).read_bytes(), package.getvalue())
            with patch("native_inputs.client_file", return_value={"file":"test.so"}):
                guard.stage(self.receipt, "ru", True, "Core")
            self.assertEqual((out / "release.cfe").read_bytes(), b"cfe")
            self.assertFalse(list(out.glob("*.ospx")))
            for name in files:
                if name.endswith(".cfe"):
                    files[name] = b"bad"
            with self.assertRaisesRegex(ValueError, "Digest mismatch"):
                guard.stage(self.receipt, "ru", True, "Core")

    def test_package_inputs(self):
        inner = io.BytesIO()
        with zipfile.ZipFile(inner, "w") as archive:
            archive.writestr("addins/OPI_Test.zip", b"input")
        path = self.folder / "demo.ospx"
        with zipfile.ZipFile(path, "w") as outer:
            outer.writestr("content.zip", inner.getvalue())
        guard.inspect_package(path, {"OPI_Test.zip": guard.hashlib.sha256(b"input").hexdigest()})
        for wrong in ({}, {"OPI_Test.zip": "0"*64}):
            with self.assertRaises(ValueError):
                guard.inspect_package(path, wrong)

    def test_missing_architectures(self):
        path = self.folder / "OPI_Test.zip"
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("MANIFEST.XML", '<bundle name="OPI_Test"/>')
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            guard.inspect_bundle(path)

    def test_wrong_architecture(self):
        path = self.folder / "OPI_Test.zip"
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("MANIFEST.XML", '<bundle name="OPI_Test"><component os="Linux" arch="x86_64" path="lib.so"/></bundle>')
            archive.writestr("lib.so", b"\x7fELF\x01\x01" + bytes(10) + b"\x03\x00\x03\x00")
        with self.assertRaisesRegex(ValueError, "architecture"):
            guard.inspect_bundle(path)

    def test_downloads(self):
        seen = []
        def fetch(url, **options):
            seen.append(url)
            data = io.BytesIO(url.split("/")[-1].encode())
            data.status = 200
            data.geturl = lambda: url
            return data

        def metadata(url):
            return {"href":"https://download/" + guard.urllib.parse.unquote(url).split("/")[-1]}

        with patch("urllib.request.urlopen", fetch), patch.object(guard, "public", metadata), patch("builtins.print"):
            guard.verify_public(self.config, self.receipt)
            self.assertEqual(len(seen), 3 * len(self.expected) + 7)
            next(iter(self.receipt["files"].values()))["sha256"] = "0"*64
            with patch("time.sleep"), self.assertRaises(ValueError):
                guard.verify_public(self.config, self.receipt)


if __name__ == "__main__":
    unittest.main()
