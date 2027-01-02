"""Select and verify Native API bundles for protected main os_linux jobs."""
import hashlib
import io
import json
import os
from pathlib import Path
import posixpath
import re
import subprocess
import sys
import tempfile
import tomllib
import zipfile
from xml.etree import ElementTree as ET

# ZIP stem, build variant, consuming test suites. Core runs with every suite.
COMPONENTS = (
    ("SQLite", "sqlite", ("core",)),
    ("MongoDB", "mongodb", ("mongodb",)),
    ("Tar", "tar", ("tar",)),
    ("RAR", "rar", ("rar",)),
    ("RCON", "rcon", ("rcon",)),
    ("7z", "sevenz", ("7z",)),
    ("FTP", "ftp", ("ftp",)),
    ("TCPServer", "tcp_server", ("tcp",)),
    ("WSServer", "ws_server", ("websocket",)),
    ("HTTPServer", "http_server", ("http",)),
    ("ZeroMQ", "zeromq", ("zeromq",)),
    ("Cryptography", "crypto", ("googledrive", "googleworkspace", "yandexdisk", "telegram", "ollama")),
    ("TCPClient", "tcp_client", ("tcp",)),
    ("WSClient", "ws_client", ("websocket",)),
    ("LDAP", "ldap", ("ldap",)),
    ("GRPC", "grpc", ("grpc",)),
    ("SSH", "ssh", ("ssh", "sftp")),
    ("MSSQL", "mssql", ("mssql",)),
    ("MySQL", "mysql", ("mysql",)),
    ("PostgreSQL", "postgres", ("postgresql",)),
    ("Lua54", "lua54", ("lua",)),
    ("LuaJIT", "luajit", ("lua",)),
)
VARIANT_SOURCES = {"lua54": "lua", "luajit": "lua"}
REPORT = Path("linux-package/native.json")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def required(requested):
    selected = set(requested.lower().split(",")) | {"core"}
    for name, variant, suites in COMPONENTS:
        if "all" in selected or selected.intersection(suites):
            yield name, variant


def inputs(variant):
    crate = VARIANT_SOURCES.get(variant, variant)
    # Follow local dependencies including patches, build deps and target tables.
    def paths(item):
        if isinstance(item, dict):
            for key, child in item.items():
                if key == "path" and isinstance(child, str):
                    yield child
                else:
                    yield from paths(child)
    pending = ["src/addins/" + crate]
    seen = set()
    while pending:
        directory = pending.pop()
        if directory in seen:
            continue
        if not directory.startswith("src/addins/"):
            raise ValueError("Path dependency outside src/addins")
        seen.add(directory)
        manifest = tomllib.loads(Path(directory, "Cargo.toml").read_text(encoding="utf-8"))
        for key, table in manifest.items():
            if key.endswith("dependencies") or key in ("patch", "target", "replace", "workspace"):
                for relative in paths(table):
                    dependency = posixpath.normpath(posixpath.join(directory, relative))
                    # Generated patches live below the crate's target directory.
                    # Its tracked preparation script, patch and lock are already inputs.
                    if key == "patch" and dependency.startswith(directory + "/target/"):
                        continue
                    pending.append(dependency)
    return sorted(seen)


def publication(revision, path):
    # Partial addins publications only advance the bundles they actually changed.
    line = git("log", "-1", "--format=%H %s", revision, "--", str(path))
    if not line:
        return None
    commit, subject = line.split(" ", 1)
    shallow = Path(git("rev-parse", "--git-path", "shallow"))
    if shallow.exists() and commit in shallow.read_text().splitlines():
        return None
    match = re.fullmatch(r"addins: publish (?:[A-Za-z0-9_]+ from )?([a-f0-9]{40})", subject)
    return match[1] if match else None


def changed(previous, current, dirs):
    if not previous:
        return True
    if subprocess.call(["git", "cat-file", "-e", previous + "^{commit}"], stderr=subprocess.DEVNULL):
        if subprocess.call(["git", "fetch", "--no-tags", "--depth=1", "origin", previous]):
            return True
    status = subprocess.call(["git", "diff", "--quiet", previous, current, "--", *dirs])
    if status not in (0, 1):
        raise RuntimeError("Cannot compare native inputs")
    return bool(status)


def client_file(path, system="Linux"):
    suffix = {"Linux": "so", "Windows": "dll"}[system]
    with zipfile.ZipFile(path) as bundle:
        manifest, = [n for n in bundle.namelist() if n.lower() == "manifest.xml"]
        root = ET.fromstring(bundle.read(manifest))
        item, = [c for c in root if c.get("os") == system and c.get("arch") == "x86_64"]
        member = item.attrib["path"]
        if (not re.fullmatch(r"[A-Za-z0-9_-]+\." + suffix, member)
                or bundle.namelist().count(member) != 1 or root.get("name") != path.stem):
            raise ValueError("Invalid client bundle " + path.name)
        return dict(file=member, sha256=hashlib.sha256(bundle.read(member)).hexdigest())


def checkout(source):
    if (os.environ.get("OPI_MODE") != "branch_check" or source != os.environ["CANDIDATE_REVISION"]
            or not re.fullmatch("[0-9a-f]{40}", source) or git("rev-parse", "HEAD") != os.environ["CI_COMMIT_SHA"]):
        raise ValueError("Expected a pinned branch checkout")
    # New crate files must enter the disposable index or git diff sees them as missing.
    git("restore", "--staged", "--worktree", "--source=" + source, "--", "src/addins")


def select(source, binaries, lang, requested):
    if os.environ.get("OPI_MODE") == "branch_check":
        if (source != os.environ["CANDIDATE_REVISION"] or
                git("rev-parse", "HEAD") != os.environ["CI_COMMIT_SHA"] or
                subprocess.call(["git", "diff", "--quiet", source, "--", "src/addins"])):
            raise ValueError("Branch native sources differ from the pinned revision")
    elif git("rev-parse", "HEAD") != source:
        raise ValueError("Native build needs the pipeline checkout")
    entries = {}
    folder = Path("src", lang, "OInt", "addins")
    with tempfile.TemporaryDirectory() as out:
        env = dict(os.environ, OPI_NATIVE_SOURCE=str(Path("src/addins").resolve()),
                   OPI_NATIVE_OUTPUT=out, OPI_NATIVE_BATCH="1", OPI_CANDIDATE_ID=source[:8])
        for name, variant in required(requested):
            path = folder / ("OPI_" + name + ".zip")
            previous = publication(binaries, path)
            dirs = inputs(variant)
            rebuild = not path.is_file() or changed(previous, source, dirs)
            print(name, "rebuild" if rebuild else "reuse", previous, flush=True)
            if rebuild:
                subprocess.run(["probe-native", variant], check=True, env=env)
                path.write_bytes(Path(out, path.name).read_bytes())
            entries[path.name] = dict(sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                                      published_from=previous, rebuilt=rebuild, inputs=dirs)
            if os.environ.get("TEST_SUITE") == "1c_linux":
                entries[path.name]["client"] = client_file(path)
    REPORT.write_text(json.dumps(dict(source=source, addins=binaries, bundles=entries), indent=2))


def verify(package):
    report = json.loads(REPORT.read_text())
    if report["source"] != REPORT.with_name("source").read_text().split()[1] or (
            report["addins"] != REPORT.with_name("addins").read_text()):
        raise ValueError("Bundle report revisions differ")
    with zipfile.ZipFile(package) as outer:
        if outer.namelist().count("content.zip") != 1:
            raise ValueError("Invalid OPM package")
        with zipfile.ZipFile(io.BytesIO(outer.read("content.zip"))) as inner:
            for name, info in report["bundles"].items():
                member = "addins/" + name
                if inner.namelist().count(member) != 1 or (
                        hashlib.sha256(inner.read(member)).hexdigest() != info["sha256"]):
                    raise ValueError("Wrong native bundle in OPM package: " + name)
                print("Verified", name)


if __name__ == "__main__":
    {"checkout": checkout, "select": select, "verify": verify}[sys.argv[1]](*sys.argv[2:])
