-- Exercise the build plan without touching Git, the stand or external APIs.
local function simulate(options, failure)
    local vars={GITLAB_CI="true",CI_COMMIT_REF_PROTECTED="true",CI_COMMIT_BRANCH="main",
        CI_JOB_NAME="BigFloppa",CI_COMMIT_SHA="abc",CI_JOB_ID="7",CI_PROJECT_DIR="workspace",
        BRANCH="main",ADDINS_BRANCH="addins",GPGKEY="test",OPI_MODE="build",
        UPLOAD_ARTIFACTS="false",SKIP_DB_UPDATE="false",ALPACA_LIGHT="false",REBUILD_ADDINS="false"}
    for k,v in pairs(options) do vars[k]=v end
    local calls={}
    local function command(line)
        calls[#calls+1]=line
        if line=="git diff --cached --quiet" then return 1 end
        return failure and line:find(failure,1,true) and 1 or 0
    end
    local function noop() end
    local O={windows=true,isfile=function() return true end,env=function(k) return vars[k] end,exec=command,write=noop,mkdirs=noop,
        read=function() return '{"primary":{"value":{"version":{"value":"2.4.0"}}}}' end,
        run=function(args) return command(table.concat(args," ")) end}
    local job=assert(loadfile("ci/lua/big-floppa.lua"))
    setfenv(job,setmetatable({
        dofile=function(path) if path=="ci/lib/os.lua" then return O end return dofile(path) end,
        os={remove=function() return true end,rename=function() return true end},
        io={stdout={flush=noop},open=function() return {write=noop,close=noop} end},print=noop,
    },{__index=_G}))
    local ok,err=pcall(job)
    local log=table.concat(calls,"\n")
    return ok,function(s) return log:find(s,1,true) end,err
end

local ok,has,err=simulate({})
assert(ok,err)
assert(has("MainProcessingScript.os")<has("git push origin HEAD:refs/heads/main"))
assert(has("CLIOutputInspector.os")<has("IBUpdater.os"))
assert(has("ReleaseFactory.os 0")<has("DocsDeployScript.os test ru"))
assert(has("DocsDeployScript.os test en"))
ok,has=simulate({BRANCH="alpaca/71",ALPACA_LIGHT="true",SKIP_DB_UPDATE="true"})
assert(ok and has("HEAD:refs/heads/alpaca/71") and has("CLIOutputInspector.os"))
assert(not has("ReleaseFactory") and not has("DocsDeploy") and not has("IBUpdater"))
ok,has=simulate({REBUILD_ADDINS="true",UPLOAD_ARTIFACTS="true"})
assert(ok and has("publish-addins.lua")<has("MainProcessingScript") and has("ReleaseFactory.os 1"))
ok,has=simulate({OPI_MODE="check",REBUILD_ADDINS="true",UPLOAD_ARTIFACTS="true"})
assert(ok and not has("git push") and not has("release.bat") and not has("oscript ./ci/os/"))
ok,has=simulate({},"MainProcessingScript")
assert(not ok and not has("git push") and not has("IBUpdater"))
assert(not simulate({BRANCH="alpaca/12",UPLOAD_ARTIFACTS="true"}))
assert(not simulate({BRANCH="../main"}))
assert(not simulate({ADDINS_BRANCH="addins & exit"}))
assert(not simulate({GPGKEY=""}))
print("BigFloppa plan checks passed")
