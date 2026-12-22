-- Load only the protected controller tree. Never accept a project URL or branch from a task.
local O=dofile("ci/lib/os.lua")
local mode=O.env("OPI_MODE")
if mode~="agent" and mode~="agent-check" and mode~="release-step" and mode~="discussion"
    and mode~="triage" then return end
assert(O.env("CI_COMMIT_REF_PROTECTED")=="true" and O.env("CI_COMMIT_BRANCH")=="main")
assert(O.env("CI_JOB_TOKEN")~="" and O.env("CI_PROJECT_ID")=="1")
local host=O.windows and "127.0.0.1" or "gitlab"
local url="http://"..host..":8929/main/alpaca.git"
local helper="!f() { if test x$1 = xget; then echo username=gitlab-ci-token; echo password=$CI_JOB_TOKEN; fi; }; f"
local function git(...)
    assert(O.run({"git",...})==0,"Cannot load the protected Alpaca runtime")
end
git("-c","http.followRedirects=false","-c","credential.helper=","-c","credential.helper="..helper,
    "fetch","--no-tags","--depth=64",url,"+refs/heads/main:refs/alpaca/main")
local rev=O.env("ALPACA_REVISION")
if rev=="" then rev="refs/alpaca/main" else
    assert(#rev==40 and rev:match("^%x+$"))
    git("merge-base","--is-ancestor",rev,"refs/alpaca/main")
end
git("update-ref","refs/alpaca/runtime",rev)
git("restore","--source=refs/alpaca/runtime","--worktree","--overlay","--","ci/alpaca",
    ":(exclude)ci/alpaca/agents/*/feelings.txt")
git("rev-parse","refs/alpaca/runtime")
