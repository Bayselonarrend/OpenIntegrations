import json
from contextlib import chdir
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import docs_site as site


class Site(unittest.TestCase):
    def test_install_requires_exact_inventory(self):
        with tempfile.TemporaryDirectory() as folder, chdir(folder), \
                patch.dict(site.os.environ, OPI_MODE="docs", CI_PIPELINE_ID="99"), \
                patch.object(site, "revision", return_value="abc"), patch("subprocess.run") as run:
            root = site.ROOT / "ru"
            for name in ("index.html", "search-doc.json", "lunr-index.json",
                         "archive/releases-archive.json", "mcp/methods.json"):
                file = root / name
                file.parent.mkdir(exist_ok=True, parents=True)
                file.write_bytes(b"test")
            meta = dict(language="ru", mode="docs", source="abc", pipeline="99", files=site.inventory(root))
            receipt = site.ROOT / "ru.json"
            for key in ("language", "mode", "source", "pipeline"):
                receipt.write_text(json.dumps(dict(meta, **{key: "wrong"})))
                with self.assertRaises(ValueError):
                    site.main("install", "ru")
            receipt.write_text(json.dumps(meta))
            for change in (lambda: file.write_bytes(b"changed"), file.unlink):
                change()
                with self.assertRaises(ValueError):
                    site.main("install", "ru")
            run.assert_not_called()
            file.write_bytes(b"test")
            site.main("install", "ru")
            self.assertEqual(run.call_args.args[0][-2:], ["install-test", "ru"])


if __name__ == "__main__":
    unittest.main()
