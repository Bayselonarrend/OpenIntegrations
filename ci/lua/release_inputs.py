"""Build from protected main. Only matching Rust trees may consume the result."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from release_guard import git, inspect_bundle, local

ROOT = Path("release-inputs")


def identity():
    config = json.loads(Path("ci/config.json").read_text(encoding="utf-8-sig"))
    return dict(pipeline=os.environ["CI_PIPELINE_ID"], source=os.environ["CI_COMMIT_SHA"],
                tree=git("rev-parse", "HEAD:src/addins"),
                version=config["primary"]["value"]["version"]["value"])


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
        selection = list(required("all"))[index-1::total]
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
            shutil.copyfile(ROOT / name, root / "OInt/addins" / name)
            shutil.copyfile(ROOT / name, root / "BSL/OpenIntegrations/src/CommonTemplates" /
                            Path(name).stem / "Template.addin")


if __name__ == "__main__":
    {"build": build, "install": install, "smoke": lambda: build(True)}[sys.argv[1]]()
