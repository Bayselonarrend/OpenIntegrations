"""Build in OpiLinux, verify before changing nginx or the release host."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path("site-output")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def revision():
    env = os.environ
    ref = env["BRANCH"]
    if (env["CI_COMMIT_REF_PROTECTED"] != "true" or env["CI_COMMIT_BRANCH"] != "main"
            or env["CI_PIPELINE_SOURCE"] != "parent_pipeline"
            or env["OPI_MODE"] not in ("build", "package", "docs", "publish")
            or git("rev-parse", "HEAD") != env["CI_COMMIT_SHA"]):
        raise ValueError("Expected protected site controls")
    if env["OPI_MODE"] == "build":
        sha = env["OPI_REVISION"]
        if not re.fullmatch("[0-9a-f]{40}", sha) or Path("generated.env").read_text().strip() != "OPI_REVISION=" + sha:
            raise ValueError("Invalid Commit receipt")
        git("fetch", "--no-tags", "--depth=1", "origin", sha)
        return sha
    if ref == "main":
        return env["CI_COMMIT_SHA"]
    git("check-ref-format", "--branch", ref)
    git("fetch", "--no-tags", "--depth=1", "origin", "refs/heads/" + ref)
    return git("rev-parse", "FETCH_HEAD")


def inventory(folder):
    files = {}
    seen = set()
    for path in folder.rglob("*"):
        key = path.relative_to(folder).as_posix()
        if path.is_symlink() or key.casefold() in seen:
            raise ValueError("Non-portable site path: " + key)
        seen.add(key.casefold())
        if path.is_file():
            files[key] = hashlib.sha256(path.read_bytes()).hexdigest()
    if not {"index.html", "lunr-index.json", "search-doc.json", "mcp/methods.json", "archive/releases-archive.json"} <= files.keys():
        raise ValueError("Incomplete site")
    return files


def main(action, lang):
    env = os.environ
    if lang not in ("ru", "en") or action not in ("build", "install"):
        raise ValueError("Invalid site job")
    source = revision()
    site = ROOT / lang
    receipt = ROOT / (lang + ".json")
    meta = dict(source=source, pipeline=env["CI_PIPELINE_ID"], language=lang, mode=env["OPI_MODE"])
    script = ["oscript", "ci/os/DocsDeployScript.os"]
    if action == "build":
        git("restore", "--source=" + source, "--worktree", "--", "docs", "media", "service", "ci/config.json", "src/ru/OInt")
        shutil.copytree("src/ru/OInt", "/opt/onescript/lib/oint")
        child = {key: env[key] for key in ("HOME", "LANG", "PATH")}
        child.update(OPI_STRICT_MEDIA="true", NODE_OPTIONS="--max-old-space-size=8192",
                     npm_config_cache="/tmp/npm", CI="true")
        subprocess.run(script + ["prepare-site", lang], env=child, check=True)
        base = Path("docs/docusaurus")
        for args in (["ci", "--no-audit", "--no-fund"], ["run", "build"]):
            subprocess.run(["npm", *args], cwd=base, env=child, check=True)
        if (base / "build/mcp/methods.json").read_bytes() != Path("docs", lang, "mcp/methods.json").read_bytes():
            raise ValueError("Unexpected MCP index")
        ROOT.mkdir()
        (base / "build").rename(site)
        receipt.write_text(json.dumps(dict(**meta, files=inventory(site))), encoding="ascii")
    else:
        if json.loads(receipt.read_bytes()) != dict(**meta, files=inventory(site)):
            raise ValueError("Site artifact differs from build")
        release = env["OPI_MODE"] == "publish"
        if release and (env["BRANCH"] != "main" or env["CI_JOB_NAME"] != "PublishDocs_" + lang):
            raise ValueError("Unexpected release destination")
        subprocess.run(script + ["install-release" if release else "install-test", lang], check=True)


if __name__ == "__main__":
    main(*sys.argv[1:])
