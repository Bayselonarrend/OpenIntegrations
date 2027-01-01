"""Build from protected main. Only matching Rust trees may consume the result."""
import json
import hashlib
import zipfile
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from release_guard import git, inspect_bundle, inspect_package, local

ROOT = Path("release-inputs")


def identity():
    config = json.loads(Path("ci/config.json").read_text(encoding="utf-8-sig"))
    return dict(pipeline=os.environ["CI_PIPELINE_ID"], source=os.environ["CI_COMMIT_SHA"],
                tree=git("rev-parse", "HEAD:src/addins"),
                version=config["primary"]["value"]["version"]["value"])


# Approximate seconds between native probes in package pipeline 3355.
# Includes shared Cargo warm-up for the first component in each old group.
COST = dict(sqlite=130, mongodb=315, tar=70, rar=245, rcon=71, sevenz=168,
            ftp=201, tcp_server=114, ws_server=89, http_server=93, zeromq=143,
            crypto=35, tcp_client=66, ws_client=192, ldap=96, grpc=167, ssh=247,
            mssql=248, mysql=113, postgres=127, lua54=89, luajit=147)


def partitions(items, total):
    # Longest-processing-time first. Keep each job's Cargo cache across its variants.
    groups = [[] for _ in range(total)]
    loads = [0] * total
    for item in sorted(items, key=lambda pair: (-COST.get(pair[1], 150), pair[1])):
        slot = loads.index(min(loads))
        groups[slot].append(item)
        loads[slot] += COST.get(item[1], 150)
    return groups


def build(smoke=False):
    from native_inputs import required
    base = identity()
    if git("rev-parse", "HEAD") != base["source"] or os.environ["CI_COMMIT_REF_PROTECTED"] != "true":
        raise ValueError("Expected protected checkout")
    index, total = int(os.environ["CI_NODE_INDEX"]), int(os.environ["CI_NODE_TOTAL"])
    if not 1 <= index <= total:
        raise ValueError("Invalid parallel job")
    ROOT.mkdir()
    files = {}
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, OPI_NATIVE_SOURCE=str(Path("src/addins").resolve()),
                   OPI_NATIVE_OUTPUT=tmp, OPI_NATIVE_BATCH="1", OPI_RELEASE_VERSION=base["version"])
        selection = partitions(required("all"), total)[index-1]
        if smoke:
            if os.environ["OPI_MODE"] != "runtime":
                raise ValueError("Unexpected smoke build")
            selection = [("Tar", "tar")]
        for name, variant in selection:
            subprocess.run(["probe-native", variant], env=env, check=True)
            path = ROOT / ("OPI_" + name + ".zip")
            shutil.copyfile(Path(tmp) / path.name, path)
            inspect_bundle(path)
            files[path.name] = local(path)["sha256"]
    (ROOT / f"{index}.json").write_text(json.dumps(dict(**base, files=files, job=os.environ["CI_JOB_ID"])))


def verify():
    base = identity()
    files = {}
    jobs = []
    for path in sorted(ROOT.glob("*.json")):
        row = json.loads(path.read_text())
        if any(row[k] != v for k, v in base.items()) or files.keys() & row["files"].keys():
            raise ValueError("Inconsistent native inputs")
        jobs.append(row["job"])
        files.update(row["files"])
    templates = Path("src/ru/BSL/OpenIntegrations/src/CommonTemplates")
    expected = {p.stem + ".zip" for p in templates.glob("*/*.mdo")
                if b"<templateType>AddIn</templateType>" in p.read_bytes()}
    if not expected or expected != files.keys():
        raise ValueError("Incomplete release input set")
    for name, sha in files.items():
        if local(ROOT / name)["sha256"] != sha:
            raise ValueError("Modified release input " + name)
    return dict(**base, jobs=jobs, files=files)


def install():
    for name in verify()["files"]:
        for lang in ("ru", "en"):
            root = Path("src", lang)
            (root / "OInt/addins").mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, root / "OInt/addins" / name)
            shutil.copyfile(ROOT / name, root / "BSL/OpenIntegrations/src/CommonTemplates" /
                            Path(name).stem / "Template.addin")


def platform_build(lang):
    if lang not in ("ru", "en"):
        raise ValueError("Invalid language")
    revision = os.environ["CI_COMMIT_SHA"]
    branch = os.environ["BRANCH"]
    if os.environ["OPI_MODE"] == "build":
        revision = os.environ["OPI_REVISION"]
    elif branch != "main":
        if branch != "release/" + identity()["version"]:
            raise ValueError("Unexpected release branch")
        subprocess.run(["git", "fetch", "--depth=1", "--no-tags", "origin", "refs/heads/" + branch], check=True)
        revision = git("rev-parse", "FETCH_HEAD")
    if not re.fullmatch("[0-9a-f]{40}", revision):
        raise ValueError("Invalid source revision")
    if revision != os.environ["CI_COMMIT_SHA"]:
        subprocess.run(["git", "fetch", "--depth=1", "--no-tags", "origin", revision], check=True)
        subprocess.run(["git", "restore", "--source=" + revision, "--worktree", "--", "src/" + lang, "ci/installer_set", "service/templates", "src/ru/cli/start.bat", "service/iss", "service/oscript.cfg", "service/oscript-lic.txt", "media", "LICENSE", "README.md"], check=True)
    install()
    subprocess.run(["probe-onec", "package"], check=True, env=dict(os.environ, TEST_LANGUAGE=lang))
    folder = Path("release-onec", lang)
    version = identity()["version"]
    for project, package in (("OInt", "oint"), ("cli", "oint-cli")):
        subprocess.run(["opm", "build", "-o", str(folder.resolve())], cwd=Path("src", lang, project), check=True)
        (folder / f"{package}-{version}.ospx").rename(folder / (package + ".ospx"))
    native = verify()
    inspect_package(folder / "oint.ospx", native["files"])
    shutil.make_archive(str(folder / "edt"), "zip", Path("src", lang, "BSL/OpenIntegrations"))
    # Supply Inno with the same unpacked payload used by the Linux packages.
    from linux_installers import unpack
    staging = Path("installer-source")
    staging.mkdir()
    for item in ("ci", "service", "media", "LICENSE", "README.md"):
        if Path(item).is_dir():
            shutil.copytree(item, staging / item)
        else:
            shutil.copyfile(item, staging / item)
    for project, package in (("OInt", "oint"), ("cli", "oint-cli")):
        unpack(folder / (package + ".ospx"), staging / "src" / lang / project)
    start = staging / "src/ru/cli/start.bat"
    start.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile("src/ru/cli/start.bat", start)
    subprocess.run(["probe-inno"], check=True, env=dict(os.environ, OPI_INSTALLER_ROOT=str(staging.resolve()),
                   OPI_INSTALLER_LANG=lang, OPI_INSTALLER_OUTPUT=str(folder.resolve()),
                   OPI_INSTALLER_ENGINE="/opt/opi/engine"))
    (folder / f"oint_{version}_installer_{lang}.exe").rename(folder / "installer.exe")
    from linux_installers import build as build_installers
    build_installers(folder, lang)
    proof = dict(source=revision, native=native, assets=assets(folder))
    (folder / "receipt.json").write_text(json.dumps(proof))


def check_xml(path, bundles):
    with zipfile.ZipFile(path) as archive:
        members = archive.namelist()
        if members.count("Configuration.xml") != 1:
            raise ValueError("Expected XML configuration at archive root")
        for name, expected in bundles.items():
            member = "CommonTemplates/" + Path(name).stem + "/Ext/Template.bin"
            if members.count(member) != 1 or hashlib.sha256(archive.read(member)).hexdigest() != expected:
                raise ValueError("Wrong XML component " + name)


ASSETS = {"cfe": "library.cfe", "cf": "library.cf", "xml": "xml.zip", "edt": "edt.zip",
          "oint-ospx": "oint.ospx", "oint-cli-ospx": "oint-cli.ospx", "installer": "installer.exe",
          "deb": "library.deb", "rpm": "library.rpm", "appimage": "library.AppImage"}


def assets(folder):
    return {kind: local(folder / path) for kind, path in ASSETS.items()}


def check_onec():
    inputs = verify()
    for lang in ("ru", "en"):
        folder = Path("release-onec", lang)
        check_xml(folder / "xml.zip", inputs["files"])
        row = json.loads((folder / "receipt.json").read_text())
        if row != dict(source=git("rev-parse", "HEAD"), native=inputs, assets=assets(folder)):
            raise ValueError("Release database inputs changed")


def collect():
    from release_guard import catalog, seal, OUT
    if os.environ["UPLOAD_ARTIFACTS"] != "false" or os.environ["BRANCH"] != "main":
        raise ValueError("Local packaging only")
    check_onec()
    install()
    version, expected = catalog(json.loads(Path("ci/config.json").read_text(encoding="utf-8-sig")))
    dest = Path(version)
    dest.mkdir()
    for name, spec in expected.items():
        shutil.copyfile(Path("release-onec", spec["language"], ASSETS[spec["kind"]]), dest / name)
    seal(version, expected)
    dest.rename(OUT / version)


if __name__ == "__main__":
    {"collect": collect, "onec": lambda: platform_build(sys.argv[2]), "check-onec": check_onec, "build": build, "install": install, "smoke": lambda: build(True)}[sys.argv[1]]()
