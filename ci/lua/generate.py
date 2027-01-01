"""Generate the source-only part of an Alpaca candidate in a disposable checkout."""
import os
from pathlib import Path
import re
import shutil
import subprocess

# Branches can predate the split or the portable generator dependencies.
CONTROLS = [
    "ci/os/MainProcessingScript.os",
    *("ci/os/internal/Classes/" + name + ".os" for name in (
        "TestCatalog", "SpellCheckMethods", "CLIMethods", "ACIndexGenerator",
        "internal/Modules/CommonTools", "internal/Classes/internal/Classes/ProjectData",
    )),
]


def git(*args):
    return subprocess.check_output(["git", "-c", "core.safecrlf=false", *args]).decode().strip()


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def snapshot():
    git("add", "-A", "--", ".", ":(exclude)big-floppa-out")
    return git("write-tree")


def preserve_spelling():
    # Localization recreates the English tree from Russian filenames. Preserve
    # the tracked spelling for case-only differences on case-insensitive hosts.
    tracked = {}
    for name in git("ls-files", "-z", "src/en").split("\0"):
        if name:
            require(name.casefold() not in tracked, "Ambiguous English path")
            tracked[name.casefold()] = Path(name)
    for path in Path("src/en").rglob("*"):
        original = tracked.get(str(path).casefold())
        if original and path.is_file() and original != path:
            require(not original.exists() and original.parent == path.parent,
                    "Conflicting generated paths")
            path.rename(original)


def generate():
    env = os.environ
    branch, sha = env["BRANCH"], env["CANDIDATE_REVISION"]
    require(all(env.get(k) == v for k, v in {
        "CI_COMMIT_BRANCH": "main", "CI_COMMIT_REF_PROTECTED": "true",
        "CI_PIPELINE_SOURCE": "parent_pipeline", "OPI_MODE": "build",
        "CANDIDATE_FUNCTIONAL": "true", "CANDIDATE_LINUX": "true",
        "UPLOAD_ARTIFACTS": "false", "ADDINS_BRANCH": "addins",
    }.items()) and not env.get("CANDIDATE_COMPONENTS") and re.fullmatch(r"alpaca/[0-9]+", branch)
        and re.fullmatch("[a-f0-9]{40}", sha) and env["CI_PIPELINE_ID"].isdigit(),
        "Expected a protected, pinned functional build")
    controls = git("rev-parse", "HEAD")
    require(controls == env["CI_COMMIT_SHA"], "Wrong generator checkout")
    steps = Path("ci/lua/generation.txt").read_text(encoding="ascii").split()
    git("fetch", "--depth=1", "--no-tags", "origin", "refs/heads/" + branch)
    require(git("rev-parse", "FETCH_HEAD") == sha, "Candidate advanced")
    git("checkout", "-f", "-B", branch, sha)
    git("fetch", "--depth=1", "--no-tags", "origin", "+refs/heads/addins:refs/remotes/origin/addins")
    subprocess.run(["bash", "src/addins/sync-addins.sh", "addins"], check=True)
    addins = git("rev-parse", "origin/addins")
    base = snapshot()
    git("restore", "--source=" + controls, "--worktree", "--", *CONTROLS)
    shutil.copytree("src/ru/OInt", "/opt/onescript/lib/oint")
    modules = "/work/spell/node_modules"
    # Do not pass Runner credentials or the encrypted test database key to OneScript.
    runtime = {k: env[k] for k in ("HOME", "LANG", "BRANCH", "OPI_MODE", "GITLAB_CI") if k in env}
    runtime.update(PATH=modules + "/.bin:" + env["PATH"], NODE_PATH=modules, OPI_CSPELL_READY="true")
    for step in steps:
        print("=== " + step + " ===", flush=True)
        subprocess.run(["oscript", "ci/os/MainProcessingScript.os"], check=True,
                       env=dict(runtime, OPI_PROCESS_STEP=step))
    git("restore", "--source=HEAD", "--worktree", "--", *CONTROLS)
    preserve_spelling()
    result = snapshot()
    changed = git("diff", "--name-only", "--no-renames", "-z", base, result).split("\0")
    for name in filter(None, changed):
        require(name.startswith(("src/", "service/")) or name == "README.md",
                "Unexpected generator output: " + name)
    out = Path("big-floppa-out")
    require(not out.is_symlink(), "Unexpected output symlink")
    out.mkdir(exist_ok=True)
    for filename in ("generated.patch", "generated.id"):
        require(not (out / filename).is_symlink(), "Unexpected generation artifact symlink")
    patch = out / "generated.patch"
    git("diff", "--binary", "--full-index", "--no-renames", "--output=" + str(patch), base, result)
    (out / "generated.id").write_text(" ".join((env["CI_PIPELINE_ID"], sha, addins, base, result)),
                                      encoding="ascii")
    print(f"Generated {result} from {base} ({patch.stat().st_size} bytes)")


if __name__ == "__main__":
    generate()
