"""Install the selected GitLab artifact before Windows YAxUnit (stand lease held)."""
import hashlib
import io
import json
import zipfile
from native_inputs import client_file
import os
from pathlib import Path
import subprocess
import tempfile

import release_guard as guard


def run(*args):
    subprocess.run(args, check=True, timeout=1200)


def windows_clients(lang, folder):
    receipt = json.loads((guard.OUT / guard.MANIFEST).read_text())
    name, = [key for key, row in receipt["files"].items()
             if row["kind"] == "oint-ospx" and row["language"] == lang]
    package = folder / "reference.ospx"
    guard.fetch(receipt["job"], receipt["version"] + "/" + name, package)
    guard.check(package, receipt["files"][name])
    guard.inspect_package(package, receipt["bundles"])
    clients = {}
    with zipfile.ZipFile(package) as outer, zipfile.ZipFile(io.BytesIO(outer.read("content.zip"))) as content:
        for bundle in receipt["bundles"]:
            path = folder / bundle
            path.write_bytes(content.read("addins/" + bundle))
            clients[path.stem] = client_file(path, "Windows")
    return clients


def prepare_native(platform, connection, lang):
    # Separate client session: never replay a functional test to install a DLL.
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        clients = windows_clients(lang, folder)
        config = json.loads(Path("service/yaxunit_conf", lang, "Core.json").read_text("utf-8-sig"))
        config["filter"]["tests"] = ["OPIt_Core.PrepareNative"]
        report, code = folder / "native.report", folder / "native.code"
        config.update(reportPath=str(report), exitCode=str(code))
        settings = folder / "setup.json"
        settings.write_text(json.dumps(config, ensure_ascii=False), encoding="utf-8")
        listing = Path("native.txt")
        with listing.open("x", encoding="utf-8") as stream:
            stream.writelines(name + "\n" for name in clients)
        try:
            run(Path(platform).with_name("1cv8c.exe"), "ENTERPRISE", connection,
                "/CRunUnitTests=" + str(settings), "/DisableStartupDialogs", "/DisableStartupMessages")
        finally:
            listing.unlink(missing_ok=True)
        module, = json.loads(report.read_text("utf-8-sig"))
        suite, = module["НаборыТестов"]
        test, = suite["Тесты"]
        if (code.read_text("utf-8-sig").strip() != "0" or module["Ошибки"] or suite["Ошибки"]
                or test["Ошибки"] or test["Статус"] != "Успешно" or test["Метод"] != "PrepareNative"
                or test["Режим"] != "КлиентУправляемоеПриложение"):
            raise ValueError("Native client setup failed")
        cache = Path(os.environ["APPDATA"], "1C/1cv8/ExtCompT")
        for name, client in clients.items():
            dll = cache / client["file"]
            if dll.is_symlink() or hashlib.sha256(dll.read_bytes()).hexdigest() != client["sha256"]:
                raise ValueError("Installed DLL differs from release: " + name)
        print("Verified Windows client DLLs:", len(clients))


def prepare():
    env = os.environ
    suite, lang = env["TEST_SUITE"], env["TEST_LANGUAGE"]
    if (env["CI_JOB_NAME"] != "PrepareTests" or env["CI_COMMIT_REF_PROTECTED"] != "true"
            or env["CI_COMMIT_BRANCH"] != "main" or env["BRANCH"] != "main"
            or env["CI_COMMIT_SHA"] != guard.git("rev-parse", "HEAD")):
        raise ValueError("Expected protected Windows release checkout")
    marker = Path(".git/opi-release-ib")
    marker.unlink(missing_ok=True)
    payload = guard.main("windows-onec", lang, suite).resolve()
    local = json.loads(Path("ci/config_global.json").read_text("utf-8-sig"))["local"]["value"]
    cfg = json.loads(Path("ci/config.json").read_text("utf-8-sig"))
    ib = cfg["localization"]["value"]["langsVars"]["value"][lang]["value"]["ib_name"]["value"]
    platform = local["onecConfig"]["value"]
    tests = Path("build/release-tests").resolve()
    tests.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as workspace:
        run("1cedtcli.exe", "-data", workspace, "-command", "export",
            "--project", Path("src", lang, "BSL/Tests").resolve(), "--configuration-files", tests)
    if not (tests / "Configuration.xml").stat().st_size:
        raise ValueError("No test extension exported")
    if suite == "1cf":
        # Git cleans this untracked directory on the next checkout. Never load a
        # release CF over the shared file database.
        root = Path.cwd() / "release-ib"
        if root.exists() or ';' in str(root):
            raise ValueError('Expected fresh release database path')
        run(platform, 'CREATEINFOBASE', f'File={root};', '/DisableStartupDialogs')
        connection = "/F" + str(root)
    else:
        connection = "/S" + local["serverName"]["value"] + "/" + ib

    def designer(*args):
        log = guard.OUT / "designer.log"
        log.unlink(missing_ok=True)
        try:
            run(platform, "DESIGNER", connection, "/DisableStartupDialogs", "/DisableStartupMessages", "/Out", log, *args)
        except subprocess.CalledProcessError:
            if log.is_file():
                print(log.read_text("utf-8-sig", errors="replace")[-900:])
            raise

    def install(path, extension=None):
        flag = ["-Extension", extension] if extension else []
        designer("/LoadConfigFromFiles" if path == tests else "/LoadCfg", path, *flag)
        designer("/UpdateDBCfg", *flag)

    install(payload, "OpenIntegrations" if suite == "1c" else None)
    install(tests, "Tests")
    if suite == "1cf":
        yax = guard.OUT / "yaxunit.cfe"
        with yax.open("wb") as stream:
            subprocess.run(["docker", "run", "--rm", "--network", "none", "--entrypoint", "cat",
                            "opi-runtime:local", "/opt/opi/yaxunit.cfe"], stdout=stream, timeout=90, check=True)
        if hashlib.sha256(yax.read_bytes()).hexdigest() != "2405b4d66c242edefef8a0d253c1a689ae420b45947b5ac4afe3ae0c409160ff":
            raise ValueError("Unexpected YAxUnit build")
        install(yax, "YAXUNIT")
        # New file databases enable safe mode by default. Only the test
        # extensions in this disposable database need access to local files.
        ibcmd = Path(platform).with_name("ibcmd.exe")
        with tempfile.TemporaryDirectory() as data:
            for name in ("Tests", "YAXUNIT"):
                run(ibcmd, "extension", "update", f"--db-path={root}", f"--data={data}",
                    f"--name={name}", "--safe-mode=no")
    prepare_native(platform, connection, lang)
    marker.write_text(" ".join([env["CI_PIPELINE_ID"], env["RELEASE_JOB"], suite, lang]), encoding="ascii")


if __name__ == "__main__":
    prepare()
