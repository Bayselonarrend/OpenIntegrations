"""Check compatibility of pre-OpiLinux topics without changing their files."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import branch_harness as harness


class BranchHarness(unittest.TestCase):
    def test_legacy(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            modules = root / "src/ru/BSL/Tests/src/CommonModules"
            core = modules / "OPIt_Core/Module.bsl"
            data = modules / "OPI_ПолучениеДанныхТестов/Module.bsl"
            oscript = root / "src/ru/OInt/tests/Modules/internal/Modules/OPI_ПолучениеДанныхТестов.os"
            for path in (core, data, oscript):
                path.parent.mkdir(parents=True)
            core.write_text("// Для Asserts", encoding="utf8")
            old = 'Результат = "host.docker.internal";'
            data.write_text("Набор = Модуль.ДобавитьТестовыйНабор(МодульТестов);\n" + old, encoding="utf8")
            oscript.write_text(old, encoding="utf8")
            for _ in range(2):
                harness.apply("HEAD", root)
            self.assertEqual(core.read_bytes().count(b"PrepareNative"), 1)
            self.assertEqual(data.read_bytes().count(b"PrepareNative"), 2)
            catalog = root / "services.json"
            catalog.write_text(json.dumps({"FTP": {"service": {"alias": "ftp"}}}))
            for suite, path in (("os_linux", oscript), ("1c_linux", data)):
                harness.route(suite, "FTP", root, catalog)
                self.assertNotIn(b"host.docker.internal", path.read_bytes())
                self.assertIn(b'"ftp"', path.read_bytes())
                with self.assertRaises(ValueError):
                    harness.route(suite, "FTP", root, catalog)


if __name__ == "__main__":
    unittest.main()
