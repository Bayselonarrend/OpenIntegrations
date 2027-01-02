-- Exercise the build plan without touching Git, the stand or external APIs.
local function simulate(options, failure, scenario)
    local vars={GITLAB_CI="true",CI_COMMIT_REF_PROTECTED="true",CI_COMMIT_BRANCH="main",
        OPI_OS_ROOT="sandbox",CI_JOB_NAME="Prepare",CI_PIPELINE_SOURCE="parent_pipeline",CI_PIPELINE_ID="42",OPI_PROCESS_STEP="",OPI_REVISION=string.rep("a",40),CI_COMMIT_SHA="abc",CI_JOB_ID="7",CI_PROJECT_DIR="workspace",
        BRANCH="main",ADDINS_BRANCH="addins",GPGKEY="test",OPI_MODE="build",
        UPLOAD_ARTIFACTS="false",SKIP_DB_UPDATE="false",ALPACA_LIGHT="false",REBUILD_ADDINS="false"}
    for k,v in pairs(options) do vars[k]=v end
    local calls={}
    local base,head,remote="a","b","a"
    if scenario=="conflict" or scenario=="advanced" then remote="c" end
    local function command(line)
        calls[#calls+1]=line
        if line=="git diff --cached --quiet" then return scenario=="retry" and 0 or 1 end
        if line:find("git rebase --onto",1,true) then
            if scenario=="conflict" then return 1 end
            base,head=remote,"d"
        end
        if line:find("git push ",1,true) and scenario=="race" and remote=="a" then
            remote="c"
            return 1
        end
        return failure and line:find(failure,1,true) and 1 or 0
    end
    local function noop() end
    local O={windows=true,trim=function(s) return s end,
        isfile=function(path) return scenario~="legacy-json" or path~="ci/lib/json.lua" end,
        env=function(k) return vars[k] or "" end,exec=command,write=noop,mkdirs=noop,
        capture=function(args)
            local refs={HEAD=head,FETCH_HEAD=remote,["HEAD~1"]=base}
            return string.rep(refs[args[4]] or "a",40),0
        end,
        read=function(path)
            if path=="big-floppa-out/generated.id" then return vars.receipt end
            if path==".git/opi-pipeline" or (scenario=="retry" and path==".git/opi-pending-push") then return "42" end
            return '{"primary":{"value":{"version":{"value":"2.4.0"}}}}' end,
        run=function(args) return command(table.concat(args," ")) end}
    local job=assert(loadfile("ci/lua/big-floppa.lua"))
    setfenv(job,setmetatable({
        dofile=function(path)
            if path=="ci/lib/os.lua" then return O end
            if path=="ci/lua/candidate.lua" then
                return {open=function() return {install=function() end,instrument=function(platform)
                    calls[#calls+1]="guard "..platform
                end} end}
            end
            if path=="ci/lib/json.lua" or path=="ci/alpaca/lib/json.lua" then
                calls[#calls+1]="json "..path
                return {encode=function(settings) assert(settings["local"].value.osPath.value=="sandbox");return "{}" end,
                    decode=function() return {["local"]={value={osPath={}}},primary={value={version={value="2.4.0"}}}} end}
            end
            return dofile(path)
        end,
        os={remove=function() return true end,rename=function() return true end},
        io={stdout={flush=noop},open=function() return {write=noop,close=noop} end},print=noop,
    },{__index=_G}))
    local ok,err=pcall(job)
    local log=table.concat(calls,"\n")
    return ok,function(s) return log:find(s,1,true) end,err
end

local function expect(job, cmd, opts, scenario)
    opts=opts or {}
    opts.CI_JOB_NAME=job
    local ok,has,err=simulate(opts,nil,scenario)
    assert(ok,err)
    assert(has(cmd),cmd)
    assert(job=="Commit" or not has("git push"))
    return has
end
expect("Prepare","sync-addins.bat")
local id={"42",string.rep("b",40),string.rep("a",40),string.rep("a",40),string.rep("a",40)}
local linux={CANDIDATE_LINUX="true",CANDIDATE_FUNCTIONAL="true",BRANCH="alpaca/71",
    CANDIDATE_REVISION=string.rep("a",40),receipt=table.concat(id," ")}
expect("Prepare","git apply --index",linux)
assert(not simulate(linux,"git apply"))
for i,original in ipairs(id) do
    id[i]=string.rep("9",40)
    linux.receipt=table.concat(id," ")
    local ok,has=simulate(linux)
    assert(not ok and not has("git push") and (i==5 or not has("git apply")))
    id[i]=original
end
linux.receipt=nil
assert(not simulate(linux))
local early={CANDIDATE_PARALLEL="true",BRANCH="alpaca/71",CANDIDATE_REVISION=string.rep("b",40),TEST_SUITE="os",TEST_LANGUAGE="ru",TEST_LIBRARY="MongoDB"}
expect("PrepareTests","test-data.lua prepare",early)
for _,suite in ipairs({"1c","1cf"}) do
    local has=expect("PrepareTests","prepare_release_onec.py",{OPI_MODE="tests",TEST_SUITE=suite,RELEASE_JOB="42"})
    assert(has("prepare_release_onec.py")<has("test-data.lua prepare"))
end
early.OPI_REVISION=string.rep("c",40)
assert(not simulate(early))
early.OPI_REVISION=string.rep("a",40)
early.CANDIDATE_PARALLEL="false"
assert(not simulate(early))
expect("Prepare","sync-addins.bat",{BRANCH="alpaca/71",CANDIDATE_REVISION=string.rep("a",40)})
assert(not simulate({BRANCH="alpaca/71",CANDIDATE_REVISION=string.rep("c",40)}))
assert(not simulate({CI_JOB_NAME="Commit",BRANCH="alpaca/71",CANDIDATE_REVISION=string.rep("a",40)},nil,"advanced"))
expect("RebuildAddins","publish-addins.lua",{REBUILD_ADDINS="true"})
expect("Versioning","MainProcessingScript.os",{OPI_PROCESS_STEP="Versioning"})
expect("Commit","HEAD:refs/heads/alpaca/71",{BRANCH="alpaca/71"})
local commit={CI_JOB_NAME="Commit"}
for _,scenario in ipairs({"advanced","race","conflict","retry"}) do
    local ok,has,err=simulate(commit,nil,scenario)
    if scenario=="conflict" then
        assert(not ok and has("git rebase --abort") and not has("git push"))
    else
        assert(ok,err)
        assert(has("git push origin HEAD:refs/heads/main"))
        if scenario=="retry" then assert(not has("git commit -m"))
        else assert(has("git rebase --onto")) end
    end
end
assert(not simulate(commit,"git push"))
assert(not simulate(commit,"git merge-base","advanced"))
expect("OpiCliCheck","CLIOutputInspector.os --parallel 4")
local cli=expect("OpiCliCheck","CLIOutputInspector.os --parallel 4",{BRANCH="alpaca/71"})
assert(cli("git checkout abc -- ci/os/internal/Classes/CLIOutputInspector.os"))
local update=expect("OpiBaseUpdate","IBUpdater.os parallel")
assert(update("place-build-hash.lua"))
local native={OPI_MODE="tests",TEST_SUITE="1c",TEST_LANGUAGE="ru",BRANCH="alpaca/71",
    CANDIDATE_COMPONENTS="mongodb",CANDIDATE_REVISION=string.rep("a",40)}
local refresh=expect("OpiBaseUpdate","IBUpdater.os server ru",native)
assert(refresh("guard 1c") and refresh("git checkout abc -- ci/lua/place-build-hash.lua ci/os/internal/Classes/IBUpdater.os"))
assert(not refresh("IBUpdater.os parallel"))
native.TEST_SUITE="1cf"
assert(not simulate(native))
native.TEST_SUITE="1c"
native.CANDIDATE_COMPONENTS=""
assert(not simulate(native))
native.TEST_LIBRARY="Core"
local core=expect("OpiBaseUpdate","IBUpdater.os server ru",native)
assert(not core("guard 1c") and not core("IBUpdater.os parallel") and core("place-build-hash.lua"))
native.CANDIDATE_REVISION=""
assert(not simulate(native))
local edt=expect("CheckEDT","IBUpdater.os",{OPI_MODE="edt"})
assert(not edt("IBUpdater.os parallel") and not edt("place-build-hash.lua"))
local release=expect("OpiRelease","ReleaseFactory.os 0",{OPI_MODE="package"})
assert(release("docker-warmup.lua"))
assert(release("json ci/lib/json.lua"))
expect("OpiRelease","ReleaseFactory.os 1",{UPLOAD_ARTIFACTS="true"})
local legacy=expect("OpiRelease","json ci/alpaca/lib/json.lua",{BRANCH="alpaca/130"},"legacy-json")
assert(not legacy("json ci/lib/json.lua"))
assert(not simulate({CI_JOB_NAME="Docs_en"}))
local has=expect("Check","-check",{OPI_MODE="check",REBUILD_ADDINS="true"})
assert(not has("release.bat") and not has("oscript ./ci/os/"))
assert(not simulate({CI_JOB_NAME="Commit",CI_PIPELINE_ID="43"}))
assert(not simulate({CI_JOB_NAME="OpiRelease",OPI_REVISION=""}))
assert(not simulate({CI_JOB_NAME="Versioning",OPI_PROCESS_STEP="Versioning"},"MainProcessingScript"))
assert(not simulate({BRANCH="alpaca/12",UPLOAD_ARTIFACTS="true"}))
assert(not simulate({BRANCH="../main"}))
assert(not simulate({ADDINS_BRANCH="addins & exit"}))
assert(not simulate({GPGKEY=""}))
print("BigFloppa plan checks passed")
