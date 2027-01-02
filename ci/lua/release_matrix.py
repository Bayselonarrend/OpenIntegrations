"""Generate protected, serialized acceptance pipelines for one sealed release."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

TARGETS = {"1cWin": "1c", "1cfWin": "1cf", "CliWin": "cli", "CliDeb": "cli_deb",
           "CliRpm": "cli_rpm", "OsWin": "os", "OsDeb": "os_deb", "OsRpm": "os_rpm"}


def generate(scope):
    env = os.environ
    release = env["RELEASE_JOB"]
    if (not re.fullmatch("[1-9][0-9]*", release) or env["BRANCH"] != "main"
            or env["CI_COMMIT_BRANCH"] != "main" or env["CI_COMMIT_REF_PROTECTED"] != "true"
            or env["OPI_MODE"] not in ("publish", "verify_release")
            or scope != ("all" if env["OPI_MODE"] == "publish" else env["TEST_LIBRARY"])
            or scope not in ("Core", "all")):
        raise ValueError("Invalid release matrix request")
    checklist = json.loads(Path("service/release-checklist.json").read_text("utf-8-sig"))
    jobs, = [step["jobs"] for step in checklist["steps"] if step["kind"] == "tests"]
    expected = {f"OPITest/OpiFullTest/Opi{target}{lang}" for target in TARGETS for lang in ("Ru", "En")}
    if set(jobs) != expected or len(jobs) != len(expected):
        raise ValueError("Review the release platform matrix")
    out = Path("release-matrix")
    out.mkdir()
    for suite in TARGETS.values():
        if scope == "Core" and suite not in ("1c", "1cf"):
            continue
        for lang in ("ru", "en"):
            variables = dict(OPI_MODE="tests", BRANCH="main", ADDINS_BRANCH="addins",
                             TEST_SUITE=suite, TEST_LANGUAGE=lang, TEST_LIBRARY=scope,
                             RELEASE_JOB=release, CANDIDATE_COMPONENTS="", CANDIDATE_REVISION="",
                             CANDIDATE_PARALLEL="false", CANDIDATE_FUNCTIONAL="false",
                             UPLOAD_ARTIFACTS="false", SKIP_DB_UPDATE="false", REBUILD_ADDINS="false",
                             GIT_CONFIG_GLOBAL="NUL", GIT_CONFIG_NOSYSTEM="1", GIT_DEPTH="1")
            subprocess.run(["lua", "ci/lua/plan.lua"], check=True, env=dict(env, **variables))
            graph = Path("pipeline.yml").read_text("utf-8")
            key = suite + "_" + lang
            if "\n" + key + "_Core:" not in graph:
                raise ValueError("Missing Core test")
            prefix = "variables: " + json.dumps(variables) + "\n"
            (out / (key + ".yml")).write_text(prefix + graph, encoding="utf-8")
            print(key, scope, "OpiRelease", release)


if __name__ == "__main__":
    generate(sys.argv[1])
