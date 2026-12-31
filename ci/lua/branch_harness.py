"""Backport only the silent installer and its YAxUnit registration in a disposable checkout."""
from pathlib import Path
import json
import os
import subprocess
import sys


def apply(revision, root=Path(".")):
    modules = Path("src/ru/BSL/Tests/src/CommonModules")
    for module, anchor, start, end in (
        ("OPIt_Core", "// Для Asserts", "Процедура PrepareNative()", "КонецПроцедуры"),
        ("OPI_ПолучениеДанныхТестов", "Набор = Модуль.ДобавитьТестовыйНабор(МодульТестов);",
         'SetupFile = Новый Файл("./native.txt");', "КонецЕсли;"),
    ):
        relative = modules / module / "Module.bsl"
        path = root / relative
        source = path.read_text(encoding="utf8")
        if "PrepareNative" in source:
            continue
        protected = subprocess.check_output(["git", "show", revision + ":" + relative.as_posix()]).decode()
        first = protected.index(start)
        block = protected[first:protected.index(end, first) + len(end)]
        if source.count(anchor) != 1 or "PrepareNative" not in block:
            raise ValueError("Unknown Core harness: " + module)
        pos = source.index(anchor)
        if module != "OPIt_Core":
            pos += len(anchor)
            block = "\n    " + block
        path.write_bytes((source[:pos] + block + "\n" + source[pos:]).encode())


def route(suite, library, root=Path("."), catalog=Path("/opt/opi/services.json")):
    if library == "Core":
        return
    alias = json.loads(catalog.read_text())[library]["service"]["alias"]
    if not alias.isascii() or not alias.replace("-", "").isalnum():
        raise ValueError("Invalid service alias")
    helper = "OPI_ПолучениеДанныхТестов"
    path = root / ("src/ru/OInt/tests/Modules/internal/Modules/" + helper + ".os"
                   if suite == "os_linux" else "src/ru/BSL/Tests/src/CommonModules/" + helper + "/Module.bsl")
    text = path.read_text(encoding="utf8")
    old = 'Результат = "host.docker.internal";'
    if text.count(old) != 1:
        raise ValueError("Unknown service address helper")
    path.write_bytes(text.replace(old, f'Результат = "{alias}";').encode())


if __name__ == "__main__":
    if os.environ["TEST_SUITE"] == "1c_linux":
        apply(sys.argv[1])
    route(os.environ["TEST_SUITE"], os.environ["TEST_LIBRARY"])
