-- One job keeps the Windows stand locked until packaging and docs finish.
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
    and env("CI_COMMIT_BRANCH")=="main" and env("CI_JOB_NAME")=="BigFloppa", "Expected protected BigFloppa job")
assert(mode=="check" or mode=="build" or mode=="package", "Invalid mode")
assert(branch:match("^[%w_][%w_./%-]*$") and not branch:find("..",1,true), "Invalid branch")
assert(addins=="addins" or addins:match("^addins%-alpaca%-%d+$"), "Invalid add-ins branch")
assert(branch:lower()~=addins and not branch:lower():match("^addins%-?"), "Expected a code branch")
local upload, skip = flag("UPLOAD_ARTIFACTS"), flag("SKIP_DB_UPDATE")
local light = flag("ALPACA_LIGHT") and not upload and branch:match("^alpaca/%d+$")
local rebuild = flag("REBUILD_ADDINS")
assert(not upload or branch=="main", "External uploads require main")
assert(env("GPGKEY")~="", "Missing protected GPGKEY")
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

-- Verify the protected variable before running code from a selected branch.
step("Encrypted build data",function()
    local key=env("CI_PROJECT_DIR")..".tmp/opi-"..env("CI_JOB_ID")..".key"
    O.write(key,env("GPGKEY"))
    local code=O.run({"gpg","--batch","--quiet","--yes","--no-symkey-cache","--pinentry-mode","loopback",
        "--passphrase-file",key,"--decrypt","--output",O.windows and "NUL" or "/dev/null","data.sqlite.gpg"})
    assert(os.remove(key),"Cannot remove temporary passphrase file")
    assert(code==0,"Cannot decrypt build data")
end)
step("Checkout "..branch,function()
    run("git","check-ref-format","--branch",branch)
    local ref="refs/heads/"..branch
    run("git","fetch","--no-tags","--depth=1","origin","+"..ref..":refs/remotes/origin/"..branch)
    -- Pin main to the reviewed pipeline revision even when another push arrives.
    run("git","checkout","-f","-B",branch,branch=="main" and env("CI_COMMIT_SHA") or "origin/"..branch)
    run("git","rev-parse","HEAD")
    run("git","config","user.name","Альпака Никита")
    run("git","config","user.email","nikita.alpaca@openintegrations.dev")
end)

if mode=="check" then
    step("Runner tools",function()
        run("git","--version")
        run("oscript","-version")
        run("gpg","--version")
        run("lua","ci/lua/tests/big-floppa.lua")
        run("lua","ci/alpaca/tests/run.lua")
        run("lua","ci/alpaca/tests/access.lua")
        run("lua","ci/alpaca/tests/mcp.lua")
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

if mode=="package" then
    assert(not upload and not rebuild and branch=="main")
    step("Sync add-ins",sync)
else
if rebuild then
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
end
step("Sync add-ins",sync)
step("OpiMain",function()
    local generator="ci/os/internal/Classes/JenkinsTestsMethods.os"
    run("git","checkout",env("CI_COMMIT_SHA"),"--",generator)
    local code=O.run({"oscript","./ci/os/MainProcessingScript.os"})
    run("git","checkout","HEAD","--",generator)
    assert(code==0,"Main processing failed")
    -- Remove the decrypted database before staging. An explicit pathspec for
    -- an ignored file can cause git add to fail even with :(exclude).
    if O.isfile("data.sqlite") then assert(os.remove("data.sqlite")) end
    run("git","add","-A","--",".",":(exclude)big-floppa-out")
    run("git","diff","--cached","--quiet","--","data.sqlite","data.sqlite.tmp","big-floppa-out")
    local diff=O.run({"git","diff","--cached","--quiet"})
    if diff==1 then
        run("git","commit","-m","Main build (GitLab CI)")
        run("git","push","origin","HEAD:refs/heads/"..branch)
    else
        assert(diff==0,"Cannot inspect generated changes")
    end
end)
step("OpiCliCheck",function() oscript("internal/Classes/CLIOutputInspector") end)
if not skip then
    step("OpiBaseUpdate",function() oscript("internal/Classes/IBUpdater") end)
end
end
if not light then
    step("OpiRelease",function()
        run("lua","ci/lua/wsl-warmup.lua")
        oscript("ReleaseFactory",upload and "1" or "0")
    end)
    local config=dofile("ci/alpaca/lib/json.lua").decode(O.read("ci/config.json"))
    local version=config.primary.value.version.value
    assert(version:match("^%d+%.%d+%.%d+$"),"Invalid release version")
    assert(os.rename(version,output.."/"..version),"Cannot collect release files")
    for _,lang in ipairs({"ru","en"}) do
        step("OpiDocsTest "..lang,function() oscript("DocsDeployScript","test",lang) end)
    end
end
