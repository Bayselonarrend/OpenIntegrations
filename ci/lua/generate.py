"""Generate the source-only part of an Alpaca candidate in a disposable checkout."""
import filecmp
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

# Branches can predate the split or the portable generator dependencies.
CONTROLS = [
    "ci/os/MainProcessingScript.os",
    *("ci/os/internal/Classes/" + name + ".os" for name in (
        "TestCatalog", "SpellCheckMethods", "CLIMethods", "ACIndexGenerator",
        "CodeExamplesMethods", "DocsGenerator", "SbslGenerator", "HashSumGenerator", "ReleasesArchiveGenerator",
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


def build_candidates(out, controls):
    """Send one four-platform ZIP per component. Only Prepare writes ci-artifacts refs."""
    requested = os.environ["CANDIDATE_COMPONENTS"]
    parts = requested.split(",")
    require(parts == sorted(set(parts)) and all(re.fullmatch("[a-z0-9_]+", p) for p in parts),
            "Invalid native components")
    tree = git("rev-parse", "HEAD:src/addins")
    ref = "refs/heads/ci-artifacts/" + "-".join([tree, controls, *parts])
    cached = git("ls-remote", "origin", ref)
    out.mkdir()
    receipt = [os.environ["CI_PIPELINE_ID"], tree, controls, requested]
    if cached:
        git("fetch", "--depth=1", "--no-tags", "origin", ref)
        require(git("rev-parse", "FETCH_HEAD") == cached.split()[0], "Candidate cache moved")
    else:
        # Always build and test a private copy, including Cargo's local patches.
        shutil.copytree("src/addins", "/work/addins")
        runtime = {k: os.environ[k] for k in ("HOME", "PATH", "CARGO_HOME", "RUSTUP_HOME", "LANG")
                   if k in os.environ}
        runtime.update(CARGO_NET_OFFLINE="true", CARGO_TARGET_DIR="/work/target",
                       OPI_NATIVE_BATCH="1", OPI_NATIVE_OUTPUT="/work/out", OPI_CANDIDATE_ID=tree)
        Path("/work/out").mkdir()

        def test(crate):
            subprocess.run(["cargo", "test", "--locked", "--manifest-path",
                            f"/work/addins/{crate}/Cargo.toml", "--lib"], env=runtime, check=True)

        test("commons/common-utils")
    for part in parts:
        variants = ("lua54", "luajit") if part == "lua" else (part,)
        names = [subprocess.check_output(["sh", "/usr/local/bin/native-catalog", "lookup", variant],
                                         text=True).strip() for variant in variants]
        release = Path("src/addins", part, "release.bat").read_text(encoding="utf-8-sig")
        require(re.findall(r"LIB_NAME=(OPI_[A-Za-z0-9_]+)", release) == names, "Wrong component names")
        for variant, name in zip(variants, names):
            archive = out / (name + ".zip")
            if cached:
                with archive.open("xb") as target:
                    subprocess.run(["git", "show", "FETCH_HEAD:src/ru/OInt/addins/" + archive.name],
                                   stdout=target, check=True)
            else:
                subprocess.run(["probe-native", variant], env=runtime, check=True)
                shutil.copyfile(Path("/work/out", archive.name), archive)
            receipt.append(git("hash-object", "--no-filters", str(archive)))
        if not cached:
            test(part)
    (out / "receipt").write_text(" ".join(receipt), encoding="ascii")


def canonical_sources():
    # Hash the bytes a clean checkout will see. Some generators write CRLF
    # even though Git normalizes those files to LF in the candidate tree.
    roots = ["src/ru", "src/en"]
    git("add", "-A", "--", *roots)
    paths = subprocess.check_output(["git", "ls-files", "-z", "--", *roots])
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["git", "checkout-index", "-z", "--stdin", "--prefix=" + tmp + "/"],
                       input=paths, check=True)
        # Runner's helper owns the checkout. Never copy directory metadata
        # or touch unchanged files. In particular, do not chmod helper-owned paths.
        for raw in paths.split(b"\0"):
            if not raw:
                continue
            dst = Path(os.fsdecode(raw))
            src = Path(tmp, dst)
            if src.is_symlink() and dst.is_symlink():
                continue
            require(not src.is_symlink() and not dst.is_symlink(), "Unexpected source symlink")
            if not filecmp.cmp(src, dst, shallow=False):
                shutil.copyfile(src, dst)


def install_candidates(folder):
    # Match the copies Prepare will install. The generated patch never carries binaries.
    for archive in folder.glob("OPI_*.zip"):
        for lang in ("ru", "en"):
            root = Path("src", lang)
            for dst in (root / "OInt/addins" / archive.name,
                        root / "BSL/OpenIntegrations/src/CommonTemplates" / archive.stem / "Template.addin"):
                require(not dst.is_symlink() and dst.resolve().is_relative_to(root.resolve()),
                        "Invalid native destination")
                require(subprocess.run(["git", "check-ignore", "-q", str(dst)]).returncode == 0,
                        "Candidate binaries must be ignored")
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(archive, dst)


def source_hash():
    """Recompute the OneScript BuildHash independently from the checkout."""
    digest = hashlib.sha256()
    for lang in ("ru", "en"):
        root = Path("src", lang)
        require(root.is_dir() and not root.is_symlink(), "Invalid source root")
        for path in sorted(root.rglob("*"), key=lambda p: p.as_posix().encode("utf-8")):
            require(not path.is_symlink(), "Unexpected symlink: " + str(path))
            if path.is_dir():
                continue
            name = path.relative_to("src").as_posix()
            if path.name in (".versionhash", "OPI_BuildHash.os") or name.endswith("/OPI_BuildHash/Module.bsl"):
                continue
            require(path.is_file(), "Invalid source: " + name)
            digest.update(f"{name}\r{path.stat().st_size}\n".encode("utf-8"))
            with path.open("rb") as source:
                for block in iter(lambda: source.read(1024 * 1024), b""):
                    digest.update(block)
    return digest.hexdigest().upper()


def verify_source_hash(before=None):
    expected = source_hash()
    require(before is None or before == expected, "BuildHash inputs changed during generation")
    markers = [Path("service/last_build_hash.txt"), Path("ci/installer_set/share/oint/.versionhash")]
    markers.extend(Path("src", lang, folder, ".versionhash")
                   for lang in ("ru", "en") for folder in ("OInt", "cli"))
    for path in markers:
        require(path.read_bytes() == expected.encode("ascii"), "BuildHash mismatch in " + str(path))
    for lang in ("ru", "en"):
        for folder, pattern in (("OInt", "OPI_BuildHash.os"), ("BSL", "OPI_BuildHash/Module.bsl")):
            modules = list(Path("src", lang, folder).rglob(pattern))
            require(len(modules) == 1, f"Missing or ambiguous BuildHash module in {lang}/{folder}")
            values = re.findall(r'(?m)^\s*LastBuildHash\s*=\s*"([^"]*)"', modules[0].read_text("utf-8-sig"))
            require(values == [expected], "BuildHash mismatch in " + str(modules[0]))
    print("Verified source BuildHash " + expected, flush=True)


def functional_checkout():
    env = os.environ
    branch, sha = env["BRANCH"], env["CANDIDATE_REVISION"]
    require(all(env.get(k) == v for k, v in {
        "CI_COMMIT_BRANCH": "main", "CI_COMMIT_REF_PROTECTED": "true",
        "CI_PIPELINE_SOURCE": "parent_pipeline", "OPI_MODE": "build",
        "CANDIDATE_FUNCTIONAL": "true",
        "UPLOAD_ARTIFACTS": "false", "ADDINS_BRANCH": "addins",
    }.items()) and re.fullmatch(r"alpaca/[0-9]+", branch)
        and re.fullmatch("[a-f0-9]{40}", sha) and env["CI_PIPELINE_ID"].isdigit(),
        "Expected a protected, pinned functional build")
    controls = git("rev-parse", "HEAD")
    require(controls == env["CI_COMMIT_SHA"], "Wrong generator checkout")
    return branch, sha, controls


def check_services(revision, runtime):
    # Reconstruct the exact source view, including any unpublished candidate ZIPs.
    out = Path("big-floppa-out")
    pipeline, source, binaries, _, _ = (out / "generated.id").read_text().split()
    require(pipeline == os.environ["CI_PIPELINE_ID"] and source == os.environ["CANDIDATE_REVISION"]
            and re.fullmatch("[a-f0-9]{40}", binaries), "Wrong generation receipt")
    git("restore", "--source=" + revision, "--worktree", "--", "src/ru", "src/en",
        "ci/installer_set/share/oint/.versionhash")
    git("fetch", "--depth=1", "--no-tags", "origin", binaries)
    paths = git("ls-tree", "-r", "--name-only", binaries, "src/ru", "src/en").splitlines()
    require(paths and all(p.endswith((".zip", "/Template.addin")) for p in paths), "Unexpected addins tree")
    git("restore", "--source=" + binaries, "--worktree", "--", *paths)
    install_candidates(out / "native")
    verify_source_hash()
    for project, stem in (("OInt", "oint"), ("cli", "oint-cli")):
        folder = Path("src/ru", project)
        subprocess.run(["opm", "build"], cwd=folder, check=True, env=runtime, timeout=180)
        package, = folder.glob(stem + "-*.ospx")
        subprocess.run(["opm", "install", "--skip-create-app", "-s", "-f", str(package)],
                       check=True, env=runtime, timeout=180)
    app = "/opt/onescript/lib/oint-cli/core/Classes/app.os"
    require(Path(app).is_file(), "Missing installed CLI")
    for step in ("McpTesting", "CliServerTesting"):
        subprocess.run(["oscript", "ci/os/MainProcessingScript.os"], check=True, timeout=180,
                       env=dict(runtime, OPI_CLI_APP=app, OPI_PROCESS_STEP=step))


def check_cli():
    branch, _, controls = functional_checkout()
    revision = os.environ["OPI_REVISION"]
    require(re.fullmatch("[a-f0-9]{40}", revision) and
            Path("generated.env").read_text().strip() == "OPI_REVISION=" + revision,
            "Missing or inconsistent Commit receipt")
    git("fetch", "--depth=1", "--no-tags", "origin", "refs/heads/" + branch)
    require(git("rev-parse", "FETCH_HEAD") == revision, "Generated branch advanced")
    # Keep the inspector and its helpers on protected main. Only inspect committed CLI inputs.
    git("restore", "--worktree", "--source=" + revision, "--", "ci/config.json",
        "src/ru/cli", "src/en/cli", "src/ru/OInt", "service/last_build_hash.txt")
    marker = Path("service/last_build_hash.txt").read_bytes()
    require(re.fullmatch(b"[0-9A-F]{64}", marker) and
            all(Path("src", lang, "cli/.versionhash").read_bytes() == marker for lang in ("ru", "en")),
            "Generated CLI BuildHash mismatch")
    runtime = {k: os.environ[k] for k in ("HOME", "LANG", "PATH")}
    check_services(revision, runtime)
    print(f"CLI {revision}, inspector {controls}", flush=True)
    subprocess.run(["oscript", "ci/os/internal/Classes/CLIOutputInspector.os", "--parallel", "8"],
                   check=True, env=runtime)


def generate():
    env = os.environ
    branch, sha, controls = functional_checkout()
    steps = Path("ci/lua/generation.txt").read_text(encoding="ascii").split()
    git("fetch", "--depth=1", "--no-tags", "origin", "refs/heads/" + branch)
    require(git("rev-parse", "FETCH_HEAD") == sha, "Candidate advanced")
    git("checkout", "-f", "-B", branch, sha)
    git("fetch", "--depth=1", "--no-tags", "origin", "+refs/heads/addins:refs/remotes/origin/addins")
    subprocess.run(["bash", "src/addins/sync-addins.sh", "addins"], check=True)
    addins = git("rev-parse", "origin/addins")
    out = Path("big-floppa-out")
    out.mkdir()
    if env.get("CANDIDATE_COMPONENTS"):
        build_candidates(out / "native", controls)
    base = snapshot()
    git("restore", "--source=" + controls, "--worktree", "--", *CONTROLS)
    shutil.copytree("src/ru/OInt", "/opt/onescript/lib/oint")
    modules = "/work/spell/node_modules"
    # Do not pass Runner credentials or the encrypted test database key to OneScript.
    runtime = {k: env[k] for k in ("HOME", "LANG", "BRANCH", "OPI_MODE", "GITLAB_CI") if k in env}
    runtime.update(PATH=modules + "/.bin:" + env["PATH"], NODE_PATH=modules, OPI_CSPELL_READY="true",
                   OPI_PUBLIC_EXAMPLES="true", OPI_STRICT_MEDIA="true")
    require(steps and steps[-1] == "HashSumGenerator", "BuildHash must be the final generator")
    for step in steps:
        if step == "HashSumGenerator":
            preserve_spelling()
            canonical_sources()
            install_candidates(out / "native")
            before = source_hash()
        print("=== " + step + " ===", flush=True)
        subprocess.run(["oscript", "ci/os/MainProcessingScript.os"], check=True,
                       env=dict(runtime, OPI_PROCESS_STEP=step))
    verify_source_hash(before)
    git("restore", "--source=HEAD", "--worktree", "--", *CONTROLS)
    # Git treats media as binary. Preserve the catalog's Windows line endings.
    catalog = Path("media/catalogs/names.json")
    catalog.write_bytes(catalog.read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
    result = snapshot()
    changed = git("diff", "--name-only", "--no-renames", "-z", base, result).split("\0")
    for name in filter(None, changed):
        require(name.startswith(("src/", "service/", "docs/")) or name in (
            "README.md", "media/catalogs/names.json", "media/catalogs/Catalog.md",
            "ci/installer_set/share/oint/.versionhash"),
                "Unexpected generator output: " + name)
    patch = out / "generated.patch"
    git("diff", "--binary", "--full-index", "--no-renames", "--output=" + str(patch), base, result)
    (out / "generated.id").write_text(" ".join((env["CI_PIPELINE_ID"], sha, addins, base, result)),
                                      encoding="ascii")
    print(f"Generated {result} from {base} ({patch.stat().st_size} bytes)")


if __name__ == "__main__":
    import sys
    if sys.argv[1:] == ["check-cli"]:
        check_cli()
    else:
        require(len(sys.argv) == 1, "Unexpected arguments")
        generate()
