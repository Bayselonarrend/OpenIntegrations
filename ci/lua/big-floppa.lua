-- Shared generation workspace is held by the parent trigger. Consumers use a pinned SHA.
local O = dofile("ci/lib/os.lua")
local env = O.env
local function flag(key)
    local value = env(key):lower()
    assert(value=="true" or value=="false", "Invalid "..key)
    return value=="true"
end

local branch, addins = env("BRANCH"), env("ADDINS_BRANCH")
local mode = env("OPI_MODE")
assert(env("GITLAB_CI")=="true" and env("CI_COMMIT_REF_PROTECTED")=="true"
    and env("CI_COMMIT_BRANCH")=="main" and env("CI_PIPELINE_SOURCE")=="parent_pipeline", "Expected protected BigFloppa job")
assert(mode=="check" or mode=="build" or mode=="package" or mode=="tests" or mode=="sonar" or mode=="publish" or mode=="generate" or mode=="docs" or mode=="edt", "Invalid mode")
assert(branch:match("^[%w_][%w_./%-]*$") and not branch:find("..",1,true), "Invalid branch")
assert(addins=="addins" or addins:match("^addins%-alpaca%-%d+$"), "Invalid add-ins branch")
assert(branch:lower()~=addins and not branch:lower():match("^addins%-?"), "Expected a code branch")
local upload = flag("UPLOAD_ARTIFACTS")
local rebuild = flag("REBUILD_ADDINS")
local releaseBranch=branch:match("^release/%d+%.%d+%.%d+$")
assert(not upload or branch=="main" or (mode=="package" and releaseBranch), "Invalid upload branch")
assert(env("CI_JOB_NAME")=="PublishOPM" or env("GPGKEY")~="", "Missing protected GPGKEY")
local output="big-floppa-out"
O.mkdirs(output)
local function run(...)
    local code = O.run({...})
    assert(code==0, tostring((...)).." returned "..code)
end
local function step(name, action)
    print("=== "..name.." ===")
    io.stdout:flush()
    action()
    local f=assert(io.open(output.."/steps.txt","a"))
    f:write(name,": OK\n")
    f:close()
end
local function sync()
    local code
    if O.windows then code=O.exec('call "src\\addins\\sync-addins.bat" '..addins)
    else code=O.run({"bash","src/addins/sync-addins.sh",addins}) end
    assert(code==0,"Add-in synchronization failed")
end
local function oscript(path,...)
    run("oscript","./ci/os/"..path..".os",...)
end

local job=env("CI_JOB_NAME")
local testing=job=="PrepareTests"
local marker=".git/opi-pipeline"
-- Older issue branches may predate split builds. Run the orchestration from the
-- protected revision and restore the branch's own files before staging changes.
local controls={"ci/lua/big-floppa.lua","ci/os/MainProcessingScript.os","ci/os/internal/Classes/TestCatalog.os"}
local function overlay(revision)
    if branch=="main" then return end
    -- Older issue branches have no TestCatalog class. Restore the exact tree, including deletions.
    run("git","restore","--source="..revision,"--staged","--worktree","--",unpack(controls))
end
local function revision(ref)
    local sha,code=O.capture({"git","rev-parse","--verify",ref})
    sha=O.trim(sha)
    assert(code==0 and #sha==40 and sha:match("^%x+$"),"Cannot resolve "..ref)
    return sha
end

-- Replay only the single local generation commit. Never force-push or resolve conflicts automatically.
local function pushGenerated()
    local ref="refs/heads/"..branch
    local previous
    for attempt=1,5 do
        run("git","fetch","--no-tags","--depth=1","origin",ref)
        local upstream=revision("FETCH_HEAD")
        if upstream==revision("HEAD") then return end
        assert(upstream~=previous,"Push failed without a concurrent branch update")
        local base=revision("HEAD~1")
        if upstream~=base then
            assert(env("CANDIDATE_REVISION")=="","Candidate branch advanced during generation")
            -- Runner checkouts are shallow. Establish ancestry before replaying anything.
            run("git","fetch","--no-tags","--depth=64","origin",ref)
            upstream=revision("FETCH_HEAD")
            assert(O.run({"git","merge-base","--is-ancestor",base,upstream})==0,
                "Cannot verify branch ancestry. Start a fresh build.")
            if O.run({"git","rebase","--onto",upstream,base})~=0 then
                O.run({"git","rebase","--abort"})
                error("Generated changes conflict with "..branch..". Resolve the conflict before retrying.")
            end
            if revision("HEAD")==upstream then return end
        end
        if O.run({"git","push","origin","HEAD:"..ref})==0 then return end
        previous=upstream
    end
    error("Could not push generated changes after five attempts")
end

if job=="Commit" or env("OPI_PROCESS_STEP")~="" then
    assert(O.read(marker)==env("CI_PIPELINE_ID"),"Generation checkout belongs to another pipeline")
    if job~="Commit" then
        assert(job==env("OPI_PROCESS_STEP"))
        oscript("MainProcessingScript")
        return
    end
    overlay("HEAD")
    if O.isfile("data.sqlite") then assert(os.remove("data.sqlite")) end
    run("git","config","user.name","Альпака Никита")
    run("git","config","user.email","nikita.alpaca@openintegrations.dev")
    if O.isfile("generated.env") then assert(os.remove("generated.env")) end
    run("git","add","-A","--",".",":(exclude)big-floppa-out")
    run("git","diff","--cached","--quiet","--","data.sqlite","data.sqlite.tmp","big-floppa-out")
    if env("CANDIDATE_COMPONENTS")~="" then
        run("git","diff","--cached","--quiet","--","src/addins")
    end
    local diff=O.run({"git","diff","--cached","--quiet"})
    if diff==1 then
        run("git","commit","-m","Main build (GitLab CI)")
        O.write(".git/opi-pending-push",env("CI_PIPELINE_ID"))
    else
        assert(diff==0,"Cannot inspect generated changes")
    end
    -- A GitLab retry after a rejected push already has a clean worktree.
    if diff==1 or O.read(".git/opi-pending-push")==env("CI_PIPELINE_ID") then
        pushGenerated()
        assert(os.remove(".git/opi-pending-push"))
    end
    O.write("generated.env","OPI_REVISION="..revision("HEAD").."\n")
    return
end
local candidate = env("CANDIDATE_COMPONENTS")~="" and dofile("ci/lua/candidate.lua").open(O)
if mode=="publish" then
    assert(branch=="main" and addins=="addins")
    sync()
    dofile("ci/lua/publish.lua")
    return
end
if mode=="sonar" then
    sync()
    oscript("internal/Classes/SonarQubeMethods")
    return
end
-- Verify the protected variable before running code from a selected branch.
if not testing then step("Encrypted build data",function()
    local key=env("CI_PROJECT_DIR")..".tmp/opi-"..env("CI_JOB_ID")..".key"
    O.write(key,env("GPGKEY"))
    local code=O.run({"gpg","--batch","--quiet","--yes","--no-symkey-cache","--pinentry-mode","loopback",
        "--passphrase-file",key,"--decrypt","--output",O.windows and "NUL" or "/dev/null","data.sqlite.gpg"})
    assert(os.remove(key),"Cannot remove temporary passphrase file")
    assert(code==0,"Cannot decrypt build data")
end) end
step("Checkout "..branch,function()
    run("git","check-ref-format","--branch",branch)
    local ref="refs/heads/"..branch
    run("git","fetch","--no-tags","--depth=1","origin","+"..ref..":refs/remotes/origin/"..branch)
    -- Pin main to the reviewed pipeline revision even when another push arrives.
    local target=branch=="main" and env("CI_COMMIT_SHA") or "origin/"..branch
    local pinned=env("CANDIDATE_REVISION")
    if pinned~="" and (job=="Prepare" or mode=="tests") then
        assert(branch:match("^alpaca/%d+$") and revision(target)==pinned,"Candidate branch changed")
    end
    if mode=="build" and job~="Prepare" and job~="RebuildAddins" then
        target=env("OPI_REVISION")
        assert(#target==40 and target:match("^%x+$"),"Missing generated revision")
        if testing then
            assert(env("CANDIDATE_PARALLEL")=="true" and pinned~="" and revision("origin/"..branch)==target,
                "Expected current generated revision")
        end
        run("git","fetch","--depth=1","origin",target)
    end
    run("git","checkout","-f","-B",branch,target)
    run("git","rev-parse","HEAD")
    run("git","config","user.name","Альпака Никита")
    run("git","config","user.email","nikita.alpaca@openintegrations.dev")
end)

if mode=="check" and not testing then
    step("Runner tools",function()
        run("git","--version")
        run("oscript","-version")
        run("gpg","--version")
        run("lua","ci/lua/tests/big-floppa.lua")
        run("lua","ci/lua/tests/edt.lua")
        run("lua","ci/lua/tests/ib-update.lua")
        run("lua","ci/lua/tests/cli-help.lua")
        run("lua","ci/lua/tests/cli-tests-methods.lua")
        run("lua","ci/lua/tests/localization.lua")
        run("lua","ci/lua/tests/parallel.lua")
        run("lua","ci/lua/tests/catalog.lua")
        run("lua","ci/lua/tests/stable.lua")
    end)
    step("Sync add-ins",sync)
    step("OneScript syntax",function()
        for _,file in ipairs({"MainProcessingScript","internal/Classes/CLIOutputInspector",
                "internal/Classes/IBUpdater","ReleaseFactory","DocsDeployScript"}) do
            run("oscript","-check","./ci/os/"..file..".os")
        end
    end)
    print("Check complete. No generated commits, DB update, rebuild or deployment.")
    return
end

if testing then
    if mode=="build" then
        run("git","checkout",env("CI_COMMIT_SHA"),"--","ci/lua/test-catalog.lua")
        dofile("ci/lua/test-catalog.lua").select(env("TEST_LANGUAGE"),env("TEST_LIBRARY"))
        if candidate then candidate.target=env("OPI_REVISION") end
    end
    sync()
    if candidate then
        run("git","checkout",env("CI_COMMIT_SHA"),"--","ci/lua/test-catalog.lua")
        candidate.install(false)
        if env("TEST_SUITE")=="os" then candidate.instrument("os") end
        O.write(".git/opi-candidate",candidate.receipt.." "..candidate.target.." "..env("CI_PIPELINE_ID"))
    end
    if branch~="main" then
        run("git","checkout",env("CI_COMMIT_SHA"),"--","ci/lua/test-catalog.lua","ci/lua/run-tests.lua","ci/lua/onec-report.lua","ci/lua/ensure-stand.lua","ci/lua/test-data.lua","ci/lua/place-build-hash.lua")
    end
    local suite=env("TEST_SUITE")
    if mode=="tests" and (suite=="1c" or suite=="1cf") and (tonumber(env("RELEASE_JOB")) or 0)>0 then
        assert(branch=="main" and addins=="addins" and not candidate and env("CANDIDATE_REVISION")=="",
            "Release 1C tests require unmodified main")
        run("python","ci/lua/prepare_release_onec.py")
    end
    run("lua","ci/lua/test-data.lua","prepare")
    return
end
if mode=="package" then assert(not rebuild and ((not upload and branch=="main") or (upload and releaseBranch))) end
if job=="RebuildAddins" then
    assert(rebuild and mode=="build")
    step("Rebuild add-ins",function()
        assert(O.windows,"Windows toolchain required for release.bat")
        sync()
        local names="crypto ftp grpc http_server ldap lua mongodb mssql mysql postgres rar rcon sevenz sqlite ssh tar tcp_client tcp_server ws_client ws_server zeromq"
        for name in names:gmatch("%S+") do
            print("Building "..name)
            local command="cd /d src\\addins\\"..name.." && call release.bat"
            if O.exec(command)~=0 then
                O.sleep(10)
                assert(O.exec(command)==0,"Rebuild failed: "..name)
            end
        end
        run("lua","src/addins/publish-addins.lua",addins)
    end)
    return
end
local function applyGenerated()
    local id=assert(O.read(output.."/generated.id"),"Missing Linux generation receipt")
    local pipeline,commit,native,base,result=id:match("^(%d+) (%x+) (%x+) (%x+) (%x+)$")
    assert(pipeline==env("CI_PIPELINE_ID") and commit==revision("HEAD") and
        native==revision("origin/addins"),"Wrong generation pipeline, branch or add-ins")
    local function tree()
        run("git","add","-A","--",".",":(exclude)big-floppa-out")
        local hash,code=O.capture({"git","write-tree"})
        assert(code==0,"Cannot snapshot generation tree")
        return O.trim(hash)
    end
    assert(tree()==base,"Generation input tree changed")
    run("git","apply","--index","--allow-empty","--whitespace=nowarn",output.."/generated.patch")
    assert(tree()==result,"Generation result tree mismatch")
end

if job=="Prepare" then
    step("Sync add-ins",sync)
    if env("CANDIDATE_FUNCTIONAL")=="true" then
        step("Check Linux generation",applyGenerated)
    end
    if candidate then candidate.install(true) end
    overlay(env("CI_COMMIT_SHA"))
    O.write(marker,env("CI_PIPELINE_ID"))
    return
end
step("Sync add-ins",sync)
if candidate then
    candidate.install(false)
    if job=="OpiBaseUpdate" then candidate.instrument("1c") end
end
if job=="OpiCliCheck" then
    -- Run the reviewed inspector even when the branch predates parallel checks.
    if branch~="main" then
        run("git","checkout",env("CI_COMMIT_SHA"),"--","ci/os/internal/Classes/CLIOutputInspector.os")
    end
    oscript("internal/Classes/CLIOutputInspector","--parallel","4")
elseif job=="OpiBaseUpdate" then
    -- Keep refresh policy on protected main, including for older candidate branches.
    if branch~="main" then
        run("git","checkout",env("CI_COMMIT_SHA"),"--","ci/lua/place-build-hash.lua","ci/os/internal/Classes/IBUpdater.os")
    end
    run("lua","ci/lua/place-build-hash.lua")
    if mode=="tests" then
        -- The checkout above already verified the branch head against CANDIDATE_REVISION.
        local lib=env("TEST_LIBRARY")
        assert(env("CANDIDATE_REVISION")~="" and env("TEST_SUITE")=="1c" and env("TEST_LANGUAGE")=="ru"
            and (candidate or (lib:match("^%w[%w_]*$") and lib:lower()~="all")),"Expected pinned 1C candidate")
        oscript("internal/Classes/IBUpdater","server",env("TEST_LANGUAGE"))
    else
        assert(mode=="build","Unexpected IB update mode")
        oscript("internal/Classes/IBUpdater","parallel")
    end
elseif job=="CheckEDT" then
    oscript("internal/Classes/IBUpdater")
elseif job=="OpiRelease" then
    if mode=="package" or upload then
        run("python","ci/lua/release_inputs.py","check-onec")
        run("python","ci/lua/release_inputs.py","install")
    end
    -- ReleaseFactory uses an absolute OPM path even on older feature branches.
    -- This checkout is disposable and is never staged by Commit.
    local runtime=env("OPI_OS_ROOT")
    assert(runtime~="","Missing Windows release runtime")
    local codec=dofile(O.isfile("ci/lib/json.lua") and "ci/lib/json.lua" or "ci/alpaca/lib/json.lua")
    local settings=codec.decode(O.read("ci/config_global.json"))
    settings["local"].value.osPath.value=runtime
    O.write("ci/config_global.json",codec.encode(settings))
    step("OpiRelease",function()
        run("lua","ci/lua/docker-warmup.lua")
        oscript("ReleaseFactory",upload and "1" or "0","manifest",(mode=="package" or upload) and "isolated" or "shared")
    end)
    local config=codec.decode(O.read("ci/config.json"))
    local version=config.primary.value.version.value
    assert(version:match("^%d+%.%d+%.%d+$"),"Invalid release version")
    assert(os.rename(version,output.."/"..version),"Cannot collect release files")
    if O.isfile("ci/lua/release_guard.py") then run("python","ci/lua/release_guard.py","packed") end
else error("Unknown job") end
