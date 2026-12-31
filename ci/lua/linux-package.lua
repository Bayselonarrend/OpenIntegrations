local O = dofile("ci/lib/os.lua")
local env = O.env
local lang, branch, addons = env("TEST_LANGUAGE"), env("BRANCH"), env("ADDINS_BRANCH")
local onec = env("TEST_SUITE") == "1c_linux"
assert(not O.windows and (onec or env("TEST_SUITE") == "os_linux"))
local isolated=env("OPI_MODE")=="branch_check"
if isolated then
    assert(branch:match("^alpaca/%d+$") and addons=="addins" and lang=="ru")
    assert(env("CANDIDATE_REVISION")~="" and env("RELEASE_JOB")=="0")
elseif onec then
    assert(branch=="main" and addons=="addins")
end
assert(lang == "ru" or lang == "en")
assert(branch:match("^[%w_][%w_./%-]*$") and not branch:find("..",1,true))
assert(addons == "addins" or addons:match("^addins%-alpaca%-%d+$"))
local function run(...)
    assert(O.run({...}) == 0, select(1,...) .. " failed")
end
local function fetch(name, depth)
    local ref = "refs/remotes/origin/" .. name
    run("git","fetch","--depth="..(depth or 1),"--no-tags","origin","+refs/heads/"..name..":"..ref)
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
local package = onec and "onec.1CD.gz" or "oint-" .. version .. ".ospx"
local receipt = env("CI_PIPELINE_ID") .. " " .. sha .. " " .. lang
-- Only protected main may execute checked-in Rust build scripts in this path.
local native = isolated or (branch=="main" and addons=="addins")
local release = (tonumber(env("RELEASE_JOB")) or 0)>0
assert(not release or native, "Release tests require main and addins")
if release then receipt=receipt.." release-"..env("RELEASE_JOB") end
local checksumFiles = package.." source addins"..(native and " native.json" or "")
if arg[1] == "build" then
    local binaries
    if not release then binaries = fetch(addons, native and 16 or 1) end
    if isolated then
        run("python3","ci/lua/native_inputs.py","checkout",sha)
        if onec then
            restore(sha, "src/ru/BSL")
            -- Legacy topics predate the silent installer. Use the protected Core harness.
            restore(env("CI_COMMIT_SHA"), "src/ru/BSL/Tests/src/CommonModules/OPIt_Core")
        end
    end
    restore(sha, dir)
    if not release then restore(binaries, dir .. "/addins") end
    assert(O.trim(assert(O.read(dir.."/.versionhash"))) == O.trim(assert(O.read("service/last_build_hash.txt"))))
    O.mkdirs(out)
    if native then
        local suites=env("TEST_LIBRARY")
        if suites=="services" then
            suites=env("OPI_SERVICE_SUITES")
            assert(suites:match("^Core,[%w_,]+$"))
        end
        if release then
            run("python3","ci/lua/release_guard.py","stage",lang,env("TEST_SUITE"),suites)
            binaries=assert(O.read(out.."/addins"))
        else
            run("python3","ci/lua/native_inputs.py","select",sha,binaries,lang,suites)
        end
    end
    if onec then
        if release then
            run("probe-onec","build","--release")
            assert(os.remove(out.."/release.cfe"))
        else run("probe-onec","build") end
    elseif not release then
        os.remove(dir.."/"..package)
        assert(O.exec("cd "..dir.." && opm build") == 0)
        assert(os.rename(dir.."/"..package, out.."/"..package))
    end
    O.write(out.."/source", receipt)
    O.write(out.."/addins", binaries)
    if native and not onec then run("python3","ci/lua/native_inputs.py","verify",out.."/"..package) end
    assert(O.exec("cd "..out.." && sha256sum "..checksumFiles.." > SHA256SUMS") == 0)
else
    assert(arg[1] == "prepare")
    assert(O.read(out.."/source") == receipt, "Package and test revisions differ")
    assert(O.exec("cd "..out.." && sha256sum -c SHA256SUMS") == 0)
    if native and not onec then run("python3","ci/lua/native_inputs.py","verify",out.."/"..package) end
    restore(sha, dir.."/tests", "service/yaxunit_conf")
    if onec then run("probe-onec","install") end
    if isolated then
        run("python3","ci/lua/branch_data.py")
        O.write(".git/opi-tests-ready",env("CI_PIPELINE_ID"))
    else
        run("lua","ci/lua/test-data.lua","prepare")
    end
end
