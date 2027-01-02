"""Bind the release catalog and public downloads to a single GitLab build."""
import hashlib
import io
import struct
import xml.etree.ElementTree as ET
import zipfile
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

OUT = Path("big-floppa-out")
MANIFEST = "release-manifest.json"


def version_key(value):
    if not re.fullmatch(r"\d+\.\d+\.\d+", value):
        raise ValueError("Invalid version")
    return tuple(map(int, value.split(".")))


def catalog(config):
    version = config["primary"]["value"]["version"]["value"]
    release = config["release"]["value"]
    languages = config["localization"]["value"]["langsVars"]["value"]
    if set(languages) != {"ru", "en"}:
        raise ValueError("Review release language matrix")
    files = {}
    for item in release["artifacts"]["value"]:
        if version_key(version) < version_key(item.get("minVersion", "0.0.0")):
            continue
        for lang in languages:
            name = item["filename"].format(version=version, lang=lang, langUpper=lang.upper())
            if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]+", name) or name in files:
                raise ValueError("Unsafe or duplicate artifact name")
            files[name] = {"kind": item["id"], "language": lang}
    if not files or len(set((i["kind"], i["language"]) for i in files.values())) != len(files):
        raise ValueError("Incomplete or ambiguous catalog")
    return version, files


def digest(stream, limit=None):
    h = hashlib.sha256()
    total = 0
    for block in iter(lambda: stream.read(1024 * 1024), b""):
        total += len(block)
        if limit is not None and total > limit:
            raise ValueError("Response larger than artifact")
        h.update(block)
    if not total:
        raise ValueError("Empty artifact")
    return {"size": total, "sha256": h.hexdigest()}


def local(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError("Expected a regular artifact: " + path.name)
    with path.open("rb") as stream:
        return digest(stream)


def inventory(folder, expected):
    if {p.name for p in folder.iterdir()} != set(expected):
        raise ValueError("Release directory differs from configured catalog")
    return {name: {**spec, **local(folder / name)} for name, spec in expected.items()}


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def identity():
    return dict(source=git("rev-parse", "HEAD"), build_hash=Path("service/last_build_hash.txt").read_text(
        encoding="utf-8-sig").strip())


def inspect_bundle(path):
    expected = {(os_name, arch) for os_name in ("Linux", "Windows") for arch in ("i386", "x86_64")}
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        manifests = [name for name in names if name.lower() == "manifest.xml"]
        if len(manifests) != 1 or len(set(names)) != len(names):
            raise ValueError("Ambiguous bundle " + path.name)
        root = ET.fromstring(archive.read(manifests[0]))
        if root.get("name") != path.stem:
            raise ValueError("Wrong component " + path.name)
        used = set()
        for item in root:
            key = item.get("os"), item.get("arch")
            member = item.attrib["path"]
            if key not in expected or member in used or member not in names:
                raise ValueError("Invalid platform or member " + member)
            used.add(member)
            expected.remove(key)
            data = archive.read(member)
            small = key[1] == "i386"
            if key[0] == "Linux":
                valid = (data[:6] == b"\x7fELF" + bytes([1 if small else 2, 1]) and
                         data[16:20] == struct.pack("<HH", 3, 3 if small else 62))
            else:
                offset = int.from_bytes(data[60:64], "little")
                valid = (data[:2] == b"MZ" and offset >= 64 and
                         data[offset:offset+6] == b"PE\0\0" + struct.pack("<H", 332 if small else 34404))
            if not valid:
                raise ValueError("Wrong binary architecture " + member)
        if expected:
            raise ValueError("Incomplete platform matrix " + path.name)


def inspect_package(path, expected):
    with zipfile.ZipFile(path) as package:
        if package.namelist().count("content.zip") != 1:
            raise ValueError("Missing or duplicate OSPX content")
        with zipfile.ZipFile(io.BytesIO(package.read("content.zip"))) as content:
            names = [name for name in content.namelist() if name.startswith("addins/") and name.endswith(".zip")]
            if sorted(names) != sorted("addins/" + name for name in expected):
                raise ValueError("Wrong OSPX bundle list")
            for name, sha in expected.items():
                if hashlib.sha256(content.read("addins/" + name)).hexdigest() != sha:
                    raise ValueError("Wrong OSPX component " + name)


def seal(version, expected):
    if os.environ["CI_JOB_NAME"] != "OpiRelease":
        raise ValueError("Expected packaging job")
    native = {}
    for lang in ("ru", "en"):
        base = Path("src") / lang
        entries = {}
        for path in (base / "OInt/addins").glob("OPI_*.zip"):
            if lang == "ru":
                inspect_bundle(path)
            entries[path.name] = local(path)["sha256"]
            template = base / "BSL/OpenIntegrations/src/CommonTemplates" / path.stem / "Template.addin"
            if local(template)["sha256"] != entries[path.name]:
                raise ValueError("Different 1C and OInt inputs: " + path.name)
        root = base / "BSL/OpenIntegrations/src/CommonTemplates"
        required = {p.stem + ".zip" for p in root.glob("*/*.mdo")
                    if b"<templateType>AddIn</templateType>" in p.read_bytes()}
        if not required or set(entries) != required or (native and native != entries):
            raise ValueError("Different language bundles")
        native = entries
    for name, spec in expected.items():
        if spec["kind"] == "oint-ospx":
            inspect_package(Path(version) / name, native)
    receipt = dict(schema=1, version=version, **identity(), project=os.environ["CI_PROJECT_ID"],
                   job=os.environ["CI_JOB_ID"], addins=git("rev-parse", "origin/"+os.environ["ADDINS_BRANCH"]),
                   bundles=native, files=inventory(Path(version), expected))
    if os.environ.get("OPI_MODE") == "package" or os.environ.get("UPLOAD_ARTIFACTS") == "true":
        from release_inputs import verify, check_onec, ASSETS
        check_onec()
        receipt["native_inputs"] = verify()
        if receipt["native_inputs"]["files"] != native:
            raise ValueError("Packaging changed native inputs")
        for name, item in receipt["files"].items():
            source = ASSETS.get(item["kind"])
            if source:
                check(Path("release-onec", item["language"], source), item)
    OUT.mkdir(exist_ok=True)
    (OUT / MANIFEST).write_text(json.dumps(receipt, indent=2, sort_keys=True) + "\n")


def validate(receipt, version, expected, revision, job, project):
    fields = dict(schema=1, version=version, project=project, job=job, **revision)
    if any(receipt.get(k) != v for k, v in fields.items()):
        raise ValueError("Release job, project or source revision changed")
    if not receipt.get("bundles") or any(not re.fullmatch(r"OPI_[a-zA-Z0-9_]+[.]zip", name) or not re.fullmatch(r"[0-9a-f]{64}", value) for name, value in receipt["bundles"].items()) or not re.fullmatch("[a-f0-9]{40}", receipt["addins"]):
        raise ValueError("Missing native inputs")
    if set(receipt["files"]) != set(expected):
        raise ValueError("Missing or extra artifacts")
    for name, spec in expected.items():
        row = receipt["files"][name]
        if (row["size"] <= 0 or not re.fullmatch("[0-9a-f]{64}", row["sha256"])
                or any(row[k] != v for k, v in spec.items())):
            raise ValueError("Invalid receipt: " + name)


class Direct(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def fetch(job, relative, dest):
    if not re.fullmatch("[1-9][0-9]*", job):
        raise ValueError("Missing release_job")
    env = os.environ
    base = env.get("OPI_ARTIFACT_API", env["CI_API_V4_URL"]).rstrip("/") + "/projects/" + env["CI_PROJECT_ID"] + "/jobs/" + job + "/artifacts/"
    request = urllib.request.Request(base + OUT.name + "/" + relative, headers={"JOB-TOKEN": env["CI_JOB_TOKEN"]})
    with urllib.request.build_opener(Direct).open(request, timeout=120) as response, dest.open("wb") as out:
        shutil.copyfileobj(response, out)


def check(path, entry):
    if any(entry[k] != v for k, v in local(path).items()):
        raise ValueError("Digest mismatch: " + path.name)
    print("SHA256", entry["sha256"], path.name, flush=True)


def public(url):
    if not url.startswith("https://"):
        raise ValueError("Expected HTTPS")
    with urllib.request.urlopen(url, timeout=90) as response:
        if not response.geturl().startswith("https://") or response.status != 200:
            raise ValueError("Invalid public response")
        return json.load(response)


def verify_public(config, receipt):
    version = receipt["version"]
    settings = config["release"]["value"]
    bases = {k: v["value"] for k, v in settings.items()}
    mirrors = {m["id"] for m in bases["mirrors"] if version_key(m.get("minVersion", "0.0.0")) <= version_key(version)}
    if mirrors - {"s3", "github", "sourcecraft", "yandex"}:
        raise ValueError("Unconfigured mirror")
    failures = []
    project = config["sourceforge"]["value"]["projectName"]["value"]
    for name, item in receipt["files"].items():
        urls = {"github": bases["githubDownloadBase"] + "/" + version + "/" + name,
                "s3": bases["s3PublicBase"] + "/versions/" + version + "/" + name,
                "yandex": "https://cloud-api.yandex.net/v1/disk/public/resources/download?" +
                urllib.parse.urlencode({"public_key": bases["yandexDiskPublicKey"], "path": "/" + version + "/" + name})}
        if item["kind"] in ("deb", "rpm", "installer"):
            urls["sourceforge"] = f"https://downloads.sourceforge.net/project/{project}/{version}/{name}"
        for mirror, url in urls.items():
            if mirror not in mirrors and mirror != "sourceforge":
                continue
            for attempt in range(3):
                try:
                    link = public(url)["href"] if mirror == "yandex" else url
                    if not link.startswith("https://"):
                        raise ValueError("Expected HTTPS download")
                    with urllib.request.urlopen(link, timeout=120) as response:
                        if response.status != 200 or not response.geturl().startswith("https://"):
                            raise ValueError("Invalid public download")
                        actual = digest(response, item["size"])
                        if actual != {k: item[k] for k in actual}:
                            raise ValueError("Download differs")
                    print("Verified", mirror, name, flush=True)
                    break
                except (OSError, ValueError, KeyError, TypeError):
                    if attempt < 2:
                        time.sleep(5 * (attempt + 1))
                    else:
                        failures.append((mirror, name))
    if "sourcecraft" in mirrors:
        # This mirror is a release page, not a file host in mirrorUtils.js.
        page = bases["sourcecraftReleaseBase"] + "/" + version
        if not page.startswith("https://"):
            raise ValueError("Expected public HTTPS release page")
        with urllib.request.urlopen(page, timeout=90) as response:
            if (response.status != 200 or response.geturl().rstrip("/") != page
                    or not response.read(1024)):
                failures.append(("sourcecraft", version))
    if failures:
        raise ValueError("Public verification failed: " + str(failures))


def stage(receipt, lang, onec, suites):
    from native_inputs import client_file, required
    out = Path("linux-package")
    version = receipt["version"]
    def download(kind, dest):
        name, = [name for name, row in receipt["files"].items()
                 if row["kind"] == kind and row["language"] == lang]
        fetch(receipt["job"], version + "/" + name, dest)
        check(dest, receipt["files"][name])
    package = out / ("oint-" + version + ".ospx")
    download("oint-ospx", package)
    inspect_package(package, receipt["bundles"])
    bundles = {name: dict(sha256=sha) for name, sha in receipt["bundles"].items()}
    if onec:
        download("cfe", out / "release.cfe")
        selected = {}
        with zipfile.ZipFile(package) as outer, tempfile.TemporaryDirectory() as tmp:
            with zipfile.ZipFile(io.BytesIO(outer.read("content.zip"))) as content:
                for name, _ in required(suites):
                    file = "OPI_" + name + ".zip"
                    path = Path(tmp) / file
                    path.write_bytes(content.read("addins/" + file))
                    selected[file] = dict(**bundles[file], client=client_file(path))
        bundles = selected
        package.unlink()
    (out / "native.json").write_text(json.dumps(dict(source=receipt["source"], addins=receipt["addins"],
                                                     bundles=bundles, release_job=receipt["job"])))
    (out / "addins").write_text(receipt["addins"])


def windows_onec(receipt, version, lang, suite):
    """Fetch exactly the sealed configuration for the selected Windows test."""
    if lang not in ("ru", "en") or suite not in ("1c", "1cf"):
        raise ValueError("Invalid Windows 1C target")
    kind = "cfe" if suite == "1c" else "cf"
    name, = [name for name, item in receipt["files"].items()
             if item["kind"] == kind and item["language"] == lang]
    OUT.mkdir(exist_ok=True)
    dest = OUT / ("release." + kind)
    fetch(receipt["job"], version + "/" + name, dest)
    check(dest, receipt["files"][name])
    return dest


def main(command, *args):
    config = json.loads(Path("ci/config.json").read_text(encoding="utf-8-sig"))
    version, expected = catalog(config)
    if command == "seal":
        return seal(version, expected)
    job = os.environ["CI_JOB_ID" if command == "packed" else "RELEASE_JOB"]
    folder = OUT / version
    manifest = OUT / MANIFEST
    if command == "test":
        with tempfile.TemporaryDirectory() as tmp:
            manifest = Path(tmp) / MANIFEST
            fetch(job, MANIFEST, manifest)
            receipt = json.loads(manifest.read_text())
            validate(receipt, version, expected, identity(), job, os.environ["CI_PROJECT_ID"])
            path = Path(args[0])
            return check(path, receipt["files"][path.name])
    if command in ("collect", "stage", "inno", "windows-onec"):
        manifest.parent.mkdir(parents=True, exist_ok=True)
        fetch(job, MANIFEST, manifest)
    receipt = json.loads(manifest.read_text())
    validate(receipt, version, expected, identity(), job, os.environ["CI_PROJECT_ID"])
    if command in ("collect", "mirrors", "verify", "stage", "inno", "windows-onec"):
        proof = receipt.get("native_inputs", {})
        if (proof.get("files") != receipt["bundles"] or not proof.get("jobs")
                or proof.get("tree") != git("rev-parse", "HEAD:src/addins")):
            raise ValueError("Expected matching OpiLinux release inputs")
    if command == "windows-onec":
        return windows_onec(receipt, version, *args)
    if command == "inno":
        lang, = args
        kinds = {"installer", "oint-ospx", "oint-cli-ospx"}
        files = {name: item for name, item in receipt["files"].items()
                 if item["language"] == lang and item["kind"] in kinds}
        if len(files) != 3 or {entry["kind"] for entry in files.values()} != kinds:
            raise ValueError("Incomplete Inno inputs")
        folder.mkdir(parents=True, exist_ok=True)
        for name, item in files.items():
            fetch(job, version + "/" + name, folder / name)
            check(folder / name, item)
        return
    if command == "stage":
        return stage(receipt, args[0], args[1] == "1c_linux", args[2])
    if command == "collect":
        folder.mkdir(parents=True, exist_ok=True)
        for name, item in receipt["files"].items():
            fetch(job, version + "/" + name, folder / name)
            check(folder / name, item)
    if inventory(folder, expected) != receipt["files"]:
        raise ValueError("Artifact content differs from release manifest")
    if command == "mirrors":
        verify_public(config, receipt)
    elif command not in ("collect", "verify", "packed"):
        raise ValueError("Unknown command")


if __name__ == "__main__":
    main(*sys.argv[1:])
