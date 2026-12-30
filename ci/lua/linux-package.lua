local O = dofile("ci/lib/os.lua")
local env = O.env
local lang, branch, addons = env("TEST_LANGUAGE"), env("BRANCH"), env("ADDINS_BRANCH")
assert(not O.windows and env("TEST_SUITE") == "os_linux")
assert(lang == "ru" or lang == "en")
assert(branch:match("^[%w_][%w_./%-]*$") and not branch:find("..",1,true))
assert(addons == "addins" or addons:match("^addins%-alpaca%-%d+$"))
local function run(...)
    assert(O.run({...}) == 0, select(1,...) .. " failed")
end
local function fetch(name)
    local ref = "refs/remotes/origin/" .. name
    run("git","fetch","--depth=1","--no-tags","origin","+refs/heads/"..name..":"..ref)
    local sha, code = O.capture({"git","rev-parse","--verify",ref})
    assert(code == 0)
    return O.trim(sha)
end

local tip = fetch(branch)
local sha = branch == "main" and env("CI_COMMIT_SHA") or tip
assert(#sha == 40 and sha:match("^%x+$"))
assert(env("CANDIDATE_REVISION") == "" or
    (branch:match("^alpaca/%d+$") and sha == env("CANDIDATE_REVISION")), "Candidate changed")
local dir = "src/" .. lang .. "/OInt"
local out = "linux-package"
local function restore(rev, ...)
    run("git","restore","--source="..rev,"--worktree","--",...)
end
restore(sha, "service/last_build_hash.txt", "ci/config.json")
local version = dofile("ci/lib/json.lua").decode(O.read("ci/config.json")).primary.value.version.value
assert(version:match("^%d+%.%d+%.%d+$"))
local package = "oint-" .. version .. ".ospx"
local receipt = env("CI_PIPELINE_ID") .. " " .. sha .. " " .. lang
if arg[1] == "build" then
    local binaries = fetch(addons)
    restore(sha, dir)
    restore(binaries, dir .. "/addins")
    assert(O.trim(assert(O.read(dir.."/.versionhash"))) == O.trim(assert(O.read("service/last_build_hash.txt"))))
    O.mkdirs(out)
    os.remove(dir.."/"..package)
    assert(O.exec("cd "..dir.." && opm build") == 0)
    assert(os.rename(dir.."/"..package, out.."/"..package))
    O.write(out.."/source", receipt)
    O.write(out.."/addins", binaries)
    assert(O.exec("cd "..out.." && sha256sum "..package.." source addins > SHA256SUMS") == 0)
else
    assert(arg[1] == "prepare")
    assert(O.read(out.."/source") == receipt, "Package and test revisions differ")
    assert(O.exec("cd "..out.." && sha256sum -c SHA256SUMS") == 0)
    restore(sha, dir.."/tests", "service/yaxunit_conf")
    run("lua","ci/lua/test-data.lua","prepare")
end
