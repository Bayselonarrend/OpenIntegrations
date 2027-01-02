-- One library per job. All environments use the same list as YAxUnit.
local O=dofile("ci/lib/os.lua")
local json=dofile("ci/lib/json.lua")
local catalog=dofile("ci/lua/test-catalog.lua")
local env=O.env
local lib,lang,suite=env("OPI_LIBRARY"),env("TEST_LANGUAGE"),env("TEST_SUITE")
assert(O.read(".git/opi-tests-ready")==env("CI_PIPELINE_ID"),"Test workspace is not ready for this pipeline")
local slot=env("CI_PROJECT_DIR"):gsub("\\","/").."/"
local methods=catalog.methods(lang,lib)
local cfg=json.decode(O.read("ci/config.json"))
local version=cfg.primary.value.version.value
assert(version:match("^%d+%.%d+%.%d+$"))
local nativeLinux=suite=="os_linux"
local dist=not nativeLinux and suite:match("_(%a+)$")
local cli=suite:match("^cli")~=nil
local container="opi-tests-"..env("CI_JOB_ID")
local function run(...)
    assert(O.run({...})==0,select(1,...).." failed")
end
local release=env("RELEASE_JOB")
local packaged=release~="" and release~="0"
local function downloadPackage(file)
    local id=release
    assert(id:match("^%d+$") and tonumber(id)>0)
    local download=slot..file
    local url=env("CI_API_V4_URL").."/projects/"..env("CI_PROJECT_ID").."/jobs/"..id..
        "/artifacts/big-floppa-out/"..version.."/"..file
    local header=env("CI_PROJECT_DIR")..".tmp/job-"..env("CI_JOB_ID")
    O.write(header,"JOB-TOKEN: "..env("CI_JOB_TOKEN").."\n")
    local code=O.run({"curl.exe","--fail","--retry","2","--retry-max-time","90","--silent","--show-error","-H","@"..header,"-o",download,url})
    assert(os.remove(header))
    assert(code==0,"Release artifact not available")
    run("python","ci/lua/release_guard.py","test",download)
    return download
end
local function installOspx(stem)
    local download=downloadPackage(stem.."-"..version.."_"..lang..".ospx")
    local package=stem.."-"..version..".ospx"
    if dist then
        run("docker","cp",download,container..":/tmp/"..package)
        run("docker","exec","-w","/tmp",container,"opm","install","-f",package)
    else
        assert(os.rename(download,slot..package))
        assert(O.exec('cd /d "'..slot..'" && call opm install -f '..package)==0,"OPM installation failed")
    end
end
local function installPackage()
    -- Windows tests use the CLI OSPX. ReleaseInno covers the EXE separately.
    if not dist then return installOspx("oint-cli") end
    local names={deb="oint_"..version.."_all_"..lang..".deb",
        rpm="oint-"..version.."-1.noarch_"..lang..".rpm"}
    local file=assert(names[dist])
    local download=downloadPackage(file)
    run("docker","cp",download,container..":/tmp/"..file)
    if dist=="deb" then run("docker","exec",container,"dpkg","-i","/tmp/"..file)
    else run("docker","exec",container,"rpm","-ivh","--replacepkgs","/tmp/"..file) end
end
local function setup()
    local dir="src/"..lang.."/OInt"
    local package="oint-"..version..".ospx"
    if nativeLinux then
        assert(not O.windows,"Use a disposable Linux executor")
        if lib=="Core" then
            run("opm","install","-f","linux-package/"..package)
        end
    elseif dist then
        assert(dist=="rpm" or dist=="deb")
        local root=O.cwd()
        run("docker","run","-d","--name",container,"--entrypoint","sleep","-w","/work",
            "--network","openintegrations-edge","--dns","172.34.0.54",
            "--env","OINT_TESTS_HOST=host.docker.internal",
            "--add-host","host.docker.internal:host-gateway",
            "--mount","type=bind,source="..root.."/.git/opi-linux,target=/shared",
            "--mount","type=bind,source="..root.."/src,target=/work/src,readonly",
            "--mount","type=bind,source="..root.."/ci,target=/work/ci,readonly",
            "--mount","type=bind,source="..root.."/service,target=/work/service,readonly",
            "opi-tests-"..dist,"infinity")
        run("docker","exec",container,"ln","-s","/shared/data.sqlite","/work/data.sqlite")
        if packaged then
            installOspx("oint")
        else
            run("docker","exec",container,"cp","-r","/work/"..dir,"/build")
            run("docker","exec","-w","/build",container,"opm","build")
            run("docker","exec","-w","/build",container,"opm","install","-f",package)
        end
    else
        -- Core is the only writer to this pipeline’s test runtime.
        assert(env("OPI_OS_ROOT")~="","Missing Windows test runtime")
        -- The parent holds the stand until all library jobs finish.
        if lib=="Core" then
            run("lua","ci/lua/ensure-stand.lua")
            if packaged then installOspx("oint")
            else assert(O.exec("cd /d "..dir.." && call opm build && call opm install -f "..package)==0,"opm failed") end
        end
    end
    if cli and (dist or lib=="Core") then installPackage() end
    if cli and not dist and lib=="Core" then
        -- Convert the registered test helpers from source even before the next full build.
        local helper=lang=="ru" and "OPI_ПолучениеДанныхТестов" or "OPI_TestDataRetrieval"
        local path="src/"..lang.."/OInt/tests/Modules/internal/Modules/"..helper..".os"
        if not (O.read(path) or ""):find("OINT_TESTS_CLI_PATH",1,true) then
            run("oscript","ci/os/internal/Classes/ConversionMethods.os")
            if lang=="en" then run("oscript","ci/os/internal/Classes/LocalizationMethods.os") end
        end
    end
end
local function onec()
    local localCfg=json.decode(O.read("ci/config_global.json"))["local"].value
    local ib=cfg.localization.value.langsVars.value[lang].value.ib_name.value
    local connection=suite=="1c" and "/S"..localCfg.serverName.value.."/"..ib
        or "/F"..cfg.tests.value.testIbPath.value.."OpenIntegrationsIB_"..lang
    if packaged then
        assert(O.read(".git/opi-release-ib")==table.concat({env("CI_PIPELINE_ID"),release,suite,lang}," "),
            "Release database does not match this test")
        if suite=="1cf" then connection="/F"..O.cwd().."/release-ib" end
    end
    local config=O.cwd().."/service/yaxunit_conf/"..lang.."/"..lib..".json"
    O.mkdirs("test_results")
    local result="test_results/"..lib..".code"
    for attempt=1,60 do
        os.remove(result)
        local report="test_results/"..lib..".report"
        os.remove(report)
        assert(not O.isfile(result) and not O.isfile(report),"Stale YAxUnit output")
        local log,code=O.capture({localCfg.vrunnerPath.value,"run","--v8version",localCfg["1cVersion"].value,
            "--nocacheuse","--ibconnection",connection,"--command","RunUnitTests="..config})
        if log:find("Не найдена лицензия") or log:find("Сеанс отсутствует или удален")
            or log:find("Операция не может быть выполнена с текущим составом лицензий") then
            if attempt<60 then O.sleep(60) end
        else
            if code~=0 or log:find("Ошибка HTTP при обращении к серверу") or log:find("Не могу установить соединение") then return false end
            for i=1,100 do
                if O.isfile(result) then return O.read(result):gsub("^\239\187\191",""):match("^%s*0%s*$")~=nil end
                O.sleep(3)
            end
            return false
        end
    end
    return false
end
local results,failed={},{}
local function record(name,ok,reason)
    if not ok then
        failed[#failed+1]=name
        if reason then print("[Failed] "..name.." "..reason) end
    end
    local xml=name:gsub("&","&amp;"):gsub('"',"&quot;"):gsub("<","&lt;")
    results[#results+1]='<testcase classname="'..suite..'.'..lang..'.'..lib..'" name="'..xml..'">'..
        (ok and "" or '<failure message="'..(reason or "Test failed")..'"/>')..'</testcase>'
    O.write(slot.."test-results.xml",'<testsuite name="'..lib..'" tests="'..#results..'" failures="'..#failed..'">'..
        table.concat(results,"\n")..'</testsuite>')
end
local function execute()
    if suite=="1c" or suite=="1cf" then
        local ok=onec()
        local path="test_results/"..lib..".report"
        local rows=dofile("ci/lua/onec-report.lua")(O.isfile(path) and O.read(path),methods,lib)
        local unsuccessful=false
        for _,row in ipairs(rows) do
            record(row.name,row.ok,row.reason)
            if not row.ok then unsuccessful=true end
        end
        if #rows==0 or (not ok and not unsuccessful) then record(lib,false,"YAxUnit exit or report failure") end
        return
    end
    setup()
    local module="./src/"..lang.."/OInt/tests/Modules/"..(cli and "OPItc_" or "OPIt_")..lib..".os"
    local prefix=""
    if cli and not dist then
        local bin=env("OPI_OS_ROOT").."/bin/oint.bat"
        assert(O.isfile(bin),"OPM did not install the CLI wrapper")
        prefix="$env:OINT_TESTS_CLI_PATH='"..bin:gsub("'","''").."'; "
    end
    for _,method in ipairs(methods) do
        -- Pass Unicode arguments through a UTF-8 file, independent of the Windows ANSI code page.
        O.write(slot.."method.txt",method)
        local cmd=dist and ("docker exec "..container.." 1testrunner") or "1testrunner"
        local code=nativeLinux and O.run({"1testrunner","-run",module,method}) or O.run({"powershell","-NoProfile","-NonInteractive","-Command",
            prefix.."$m=Get-Content -Raw -Encoding UTF8 ($env:CI_PROJECT_DIR + '/method.txt'); & "..cmd.." -run "..module.." $m; exit $LASTEXITCODE"})
        record(method,code==0)
        if code~=0 and lib=="Core" then break end
    end
end
local ok,err=pcall(execute)
if dist then O.run({"docker","rm","-f",container}) end
assert(ok,err)
print(("Job total: %d tests, %d failed"):format(#results,#failed))
assert(#failed==0,"Failed tests: "..table.concat(failed,", "))

if env("CANDIDATE_COMPONENTS")~="" and lib==env("TEST_LIBRARY") then
    local proof=assert(O.read(".git/opi-candidate"))
    assert(proof:match(" (%d+)$")==env("CI_PIPELINE_ID"),"Stale candidate receipt")
    assert(#results>0,"No executed tests")
    O.write(slot.."candidate.txt",proof.." "..suite.." "..lib)
else
    O.write(slot.."candidate.txt","no candidate")
end
