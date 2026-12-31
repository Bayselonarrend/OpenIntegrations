"""Offline branch check. Never decrypt shared test data or report full Core coverage."""
import json
from pathlib import Path
import sqlite3

core = Path("service/yaxunit_conf/ru/Core.json")
config = json.loads(core.read_text(encoding="utf-8-sig"))
method = "OPIt_Core.ПроверитьСоответствиеИБПоследнейСборке"
if method not in config["filter"]["tests"]:
    raise ValueError("Missing build hash test")
config["filter"]["tests"] = [method]
core.write_text(json.dumps(config, ensure_ascii=False), encoding="utf-8")
with sqlite3.connect("file:data.sqlite?mode=rwc", uri=True) as db:
    db.execute("CREATE TABLE test_params(key TEXT PRIMARY KEY, value TEXT, type TEXT)")
print("Offline Core: build hash only. External integration tests require full acceptance.")
