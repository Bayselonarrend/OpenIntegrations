-- Render the test graph without creating any files or touching the stand.
local O=dofile("ci/lib/os.lua")
local function render(mode,suite,language,library,extra)
    local yaml
    local vars={OPI_MODE=mode,TEST_SUITE=suite,TEST_LANGUAGE=language,TEST_LIBRARY=library,BRANCH="main",ADDINS_BRANCH="addins",RELEASE_JOB="1"}
    if extra then for key,value in pairs(extra) do vars[key]=value end end
    local calls=extra and extra.calls
    local mock=setmetatable({
        read=function(path)
            if path=="/opt/opi/services.json" then
                return vars.catalog or [[{"MongoDB":{"service":{"alias":"mongodb","name":"mongo:6.0","variables":{"HEALTHCHECK_TCP_PORT":"27017"}}}}]]
            end
            return O.read(path)
        end,
        env=function(k) return vars[k] or "" end,
        write=function(path,s) assert(path=="pipeline.yml");yaml=s end,
        run=function(args)
            if calls then calls[#calls+1]=table.concat(args," ") end
            return 0
        end
    },{__index=O})
    local plan=assert(loadfile("ci/lua/plan.lua"))
    setfenv(plan,setmetatable({arg={},
        dofile=function(path) if path=="ci/lib/os.lua" then return mock end return dofile(path) end
    },{__index=_G}))
    plan()
    return assert(yaml), calls
end
for _,mode in ipairs({"generate","build","package","publish","tests"}) do
    local yaml=render(mode,"os","ru","Core")
    assert(yaml:find("Stale OneScript runtime",1,true) and yaml:find("OPI_OS_ROOT",1,true))
end
for _,suite in ipairs({"os_linux","os_deb","os_rpm","1c"}) do
    assert(not render("tests",suite,"ru","Core"):find("OPI_OS_ROOT",1,true))
end
local function graph(suite,language)
    local yaml=render("tests",suite,language,"all")
    local prefix=suite.."_"..language.."_"
    local count=0
    for lib,stage in yaml:gmatch("\n"..prefix.."([%w_]+):\n  stage: (%w+)") do
        assert(stage==(lib=="Core" and "core" or "tests"),lib)
        count=count+1
    end
    assert(count>2 and not yaml:find("opi-test-data",1,true))
    assert(yaml:find("PrepareTests:\n  stage: test_setup",1,true))
    assert(yaml:find("default:\n  tags: [opi-build]",1,true))
    assert(yaml:find(".test_slot:\n  tags: [opi-tests]",1,true))
    assert(yaml:find("PrepareTests:\n  stage: test_setup\n  extends: .job\n  tags: [opi-tests]",1,true))
    assert(yaml:find("GIT_STRATEGY: empty",1,true))
    assert(yaml:find("SaveTestData:\n  stage: save\n  extends: .test_slot\n  when: always",1,true))
    return count
end
local pinned={CANDIDATE_PARALLEL="true",CANDIDATE_REVISION=string.rep("a",40),BRANCH="alpaca/42",CANDIDATE_COMPONENTS="mongodb"}
for _,suite in ipairs({"os","1c"}) do
    local details={CANDIDATE_REVISION=pinned.CANDIDATE_REVISION,BRANCH=pinned.BRANCH,
        CANDIDATE_PARALLEL=tostring(suite=="os"),CANDIDATE_FUNCTIONAL="true",RELEASE_JOB="0",CANDIDATE_LINUX="true"}
    local graph=render("build",suite,"ru","MongoDB",details)
    assert(graph:find("CheckLinux:",1,true) and graph:find("OpiCliCheck:",1,true))
    assert(graph:find("GenerateLinux:\n  stage: .pre\n  extends: .job\n  image: opi-runtime:local\n  tags: [opi-linux]\n  environment: null",1,true))
    assert(graph:find("needs: [{ job: GenerateLinux, artifacts: true }]",1,true))
    for name in O.read("ci/lua/generation.txt"):gmatch("%S+") do
        assert(not graph:find("\n"..name..":",1,true),name)
    end
    for _,name in ipairs({"LocalUpdater","McpTesting","CliServerTesting"}) do
        assert(not graph:find("\n"..name..":",1,true))
    end
    for _,name in ipairs({"SonarQubeMethods","Commit"}) do
        assert(graph:find("\n"..name..":",1,true),name)
    end
    assert(not graph:find("DraftMethods:",1,true))
    assert(graph:find("OpiCliCheck:\n  stage: verify\n  extends: .job\n  image: opi-runtime:local\n  tags: [opi-linux]",1,true))
    assert(graph:find("ci/lua/generate.py check-cli",1,true))
    assert(graph:find("TEST_SUITE="..suite.."_linux",1,true))
    assert(graph:find("artifacts: true }, { job: Commit, artifacts: true }]",1,true))
    assert(graph:find("OPI_REVISION:?",1,true))
    assert(not pcall(render,"build",suite,"ru","Telegram",details))
end
local steps=O.read("ci/lua/generation.txt")
assert(steps:match("SbslGenerator%s+HashSumGenerator%s*$"))
local early=render("build","os","ru","MongoDB",pinned)
for name in steps:gmatch("%S+") do
    assert(early:find("\n"..name..":",1,true),"Missing legacy step "..name)
end
assert(not early:find("GenerateLinux:",1,true) and early:find("DictionariesMethods:",1,true))
assert(early:find("needs: [{ job: Commit, artifacts: true }]",1,true))
assert(early:find("needs: [{ job: PrepareTests, artifacts: false }]",1,true))
assert(early:find("needs: [{ job: os_ru_Core, artifacts: false }]",1,true))
for _,job in ipairs({"OpiRelease","Docs_ru","Docs_en","OpiCliCheck","SaveTestData","os_ru_MongoDB"}) do
    assert(early:find("\n"..job..":",1,true))
end
assert(not pcall(render,"build","1c","ru","MongoDB",pinned))
assert(not pcall(render,"build","os","ru","all",pinned))
assert(not pcall(render,"tests","os","ru","MongoDB",pinned))
assert(not render("build","os","ru","MongoDB"):find("PrepareTests:",1,true))
local scoped={RELEASE_JOB="0",CANDIDATE_FUNCTIONAL="true",CANDIDATE_PARALLEL="true",CANDIDATE_REVISION=pinned.CANDIDATE_REVISION,BRANCH=pinned.BRANCH}
local functional=render("build","os","ru","MongoDB",scoped)
assert(functional:find("os_ru_Core:") and functional:find("os_ru_MongoDB:") and functional:find("SaveTestData:"))
scoped.CANDIDATE_PARALLEL="false"
local server=render("build","1c","ru","Core",scoped)
for _,graph in ipairs({functional,server}) do
    assert(not graph:find("DraftMethods:",1,true))
    assert(graph:find("opi-main-i42",1,true))
    assert(not graph:find('opi-main"',1,true))
    assert(graph:find("Commit:") and graph:find("OpiCliCheck:") and graph:find("GenerateLinux:") and not graph:find("DictionariesMethods:"))
    assert(not graph:find("OpiBaseUpdate:") and not graph:find("OpiRelease:") and not graph:find("Docs_"))
end
for _,case in ipairs({{"build","os","Core"},{"build","1cf","Core"},{"build","1c","all"},{"package","1c","Core"},{"tests","1c","Core"}}) do
    assert(not pcall(render,case[1],case[2],"ru",case[3],scoped))
end
-- Keep the planner and parent resource selector in sync. All consumers,
-- including SaveTestData and the OneScript owner checks, must follow the writer.
local parent=assert(O.read(".gitlab-ci.yml"))
assert(parent:find([[$CANDIDATE_FUNCTIONAL == "true" && $CANDIDATE_COMPONENTS == "" && ($TEST_SUITE == "1c" || ($TEST_SUITE == "os" && $TEST_LIBRARY == "Core"))]],1,true))
local function workspace(suite,library,components,issue,expected)
    local graph=render("build",suite,"ru",library,{CANDIDATE_FUNCTIONAL="true",
        CANDIDATE_PARALLEL=tostring(suite=="os"),CANDIDATE_REVISION=pinned.CANDIDATE_REVISION,
        BRANCH="alpaca/"..issue,CANDIDATE_COMPONENTS=components})
    for _,dir in ipairs({"opi-main","opi-tests"}) do
        local path=dir..expected
        assert(graph:find("CI_BUILDS_DIR '"..path.."'",1,true))
        if dir=="opi-main" or suite=="os" then
            assert(graph:find('CI_BUILDS_DIR/'..path..'"',1,true))
        end
    end
    for path in graph:gmatch("CI_BUILDS_DIR[/ ']+(opi%-[%w%-]+)") do
        if path:match("^opi%-main") or path:match("^opi%-tests") then
            assert(path=="opi-main"..expected or path=="opi-tests"..expected,path)
        end
    end
    if suite=="os" then
        assert(graph:find("opi-tests"..expected.."/.git/opi-tests-ready",1,true))
        assert(graph:find("tags: [opi-tests]",1,true))
    end
end
workspace("os","Core","","42","-i42")
workspace("os","Core","sqlite","42","-i42-s")
workspace("os","MongoDB","","42","-i42-s")
workspace("1c","MongoDB","","42","-i42")
workspace("1c","Core","sqlite","42","-i42-s")
workspace("os","Core","","43","-i43")
assert(functional:find("CI_BUILDS_DIR/opi-tests-i42-s",1,true))
assert(functional:find("tags: [opi-tests]",1,true))
assert(functional:find("CI_BUILDS_DIR 'opi-tests-i42-s'",1,true))
assert(render("build","os","ru","Core"):find("DraftMethods:",1,true))
scoped.CANDIDATE_COMPONENTS="mongodb"
local native=render("build","1c","ru","MongoDB",scoped)
assert(native:find("generated.patch\n      - big-floppa-out/native/\n    expire_in",1,true))
assert(not native:find("CheckLinux:",1,true))
scoped.CANDIDATE_COMPONENTS=nil
scoped.BRANCH="main"
assert(not pcall(render,"build","1c","ru","Core",scoped))
scoped.BRANCH=pinned.BRANCH
scoped.CANDIDATE_FUNCTIONAL="false"
local test=render("tests","1c","ru","Core",scoped)
assert(test:find("OpiBaseUpdate:")<test:find("PrepareTests:") and test:find("1c_ru_Core:"))
assert(not render("tests","os","ru","Core",scoped):find("OpiBaseUpdate:"))
scoped.CANDIDATE_REVISION=""
assert(not render("tests","1c","ru","Core",scoped):find("OpiBaseUpdate:"))
pinned.ALPACA_LIGHT="true"
local light=render("build","os","ru","MongoDB",pinned)
assert(not light:find("OpiRelease:",1,true) and light:find("OpiCliCheck:",1,true))
local packaging=render("package","os","ru","Core")
assert(packaging:find("ReleaseInputs:",1,true))
for _,language in ipairs({"ru","en"}) do
    assert(packaging:find("ReleasePlatform_"..language..":",1,true))
    assert(packaging:find("release_inputs.py onec "..language,1,true))
end
assert(render("build","os","ru","Core",{UPLOAD_ARTIFACTS="true"}):find("ReleaseInputs:",1,true))
assert(not render("build","os","ru","Core"):find("ReleaseInputs:",1,true))
for _,mode in ipairs({"verify_release","publish"}) do
    for _,id in ipairs({"0","","1e3","-2"}) do
        assert(not pcall(render,mode,"os","ru","Core",{RELEASE_JOB=id}))
    end
end
local dry=render("verify_release","os","ru","Core")
assert(dry:find("ReleaseCore_1c_linux_en:",1,true) and dry:find("release_guard.py collect",1,true))
local _, locks=dry:gsub("resource_group: opi%-release%-onec", "")
assert(locks==2)
for _,forbidden in ipairs({"PublishGit:", "PublishDocs_", "PublishOPM:", "SourceForge:", "UpdateStable:"}) do
    assert(not dry:find(forbidden,1,true))
end
local publication=render("publish","os","ru","Core")
local full=render("verify_release","os","ru","all")
assert(not pcall(render,"verify_release","os","ru","FTP"))
assert(not full:find("PublishGit:",1,true))
for _,g in ipairs({dry,full,publication}) do
    local expected=g==dry and 4 or 16
    local _,count=g:gsub("strategy: mirror","")
    assert(count==expected)
    local last=g:find("release_test,",1,true)
    for _,suite in ipairs({"1c","1cf","cli","cli_deb","cli_rpm","os","os_deb","os_rpm"}) do
        for _,lang in ipairs({"ru","en"}) do
            local key=suite.."_"..lang
            if expected==16 or suite:sub(1,2)=="1c" then
                local pos=assert(g:find("accept_"..key..",",1,true))
                assert(pos>last and pos<g:find("site_ru,",1,true))
                last=pos
                assert(g:find("artifact: release-matrix/"..key..".yml",1,true))
            end
        end
    end
end
for _,graph in ipairs({packaging,publication,render("docs","os","ru","Core"),render("build","os","ru","Core")}) do
    for _,lang in ipairs({"ru","en"}) do
        assert(graph:find("BuildDocs_"..lang..":",1,true))
        assert(graph:find("docs_site.py build "..lang,1,true))
        assert(graph:find("docs_site.py install "..lang,1,true))
    end
end
assert(not dry:find("docs_site.py",1,true))
for _,graph in ipairs({dry,publication}) do
    local _,total=graph:gsub("\nReleaseCore_[%w_]+:","")
    assert(total==16)
    assert(graph:find("release_build, release_test, accept_1c_ru",1,true))
    assert(graph:find("site_ru, process, commit",1,true))
    for _,language in ipairs({"ru","en"}) do
        for _,suite in ipairs({"os","cli","os_deb","os_rpm","cli_deb","cli_rpm"}) do
            local name="ReleaseCore_"..suite.."_"..language
            local job=assert(graph:match("\n"..name..":(.-)junit: test%-results%.xml"),name)
            assert(job:find("stage: release_test",1,true) and job:find("tags: [opi-tests]",1,true))
            assert(job:find("resource_group: opi-release-core-"..language.."\n",1,true))
            assert(job:find("GIT_STRATEGY: clone",1,true) and job:find("opi-rc-$CI_CONCURRENT_ID",1,true))
            assert(job:find("TEST_SUITE = '"..suite.."'",1,true) and job:find("TEST_LANGUAGE = '"..language.."'",1,true))
            assert(job:find("test-data.lua prepare",1,true)<job:find("run-tests.lua",1,true))
            assert(job:find("test-data.lua cleanup",1,true) and not job:find("allow_failure",1,true))
            assert((job:find("OPI_OS_ROOT",1,true)~=nil)==(suite=="os" or suite=="cli"))
        end
        assert(graph:find("ReleaseInno_"..language..":\n  stage: release_test",1,true))
        assert(graph:find("release_guard.py inno "..language,1,true))
        assert(graph:find("check-inno.py big-floppa-out "..language,1,true))
    end
end
for _,suffix in ipairs({"os_linux_ru","os_linux_en","1c_linux_ru","1c_linux_en"}) do
    assert(publication:find("ReleaseCore_"..suffix..":",1,true))
    assert(publication:find("dependencies: [ReleaseBuild_"..suffix.."]",1,true))
end
assert(publication:find("PublishOPM:\n  stage: verify\n  extends: .job\n  dependencies: [ValidateRelease]",1,true))
assert(publication:find("VerifyDownloads:",1,true) and publication:find("UpdateStable:\n  stage: save",1,true))
assert(not O.read("ci/lua/publish.lua"):find("opm build",1,true))
local ib=render("tests","1c_linux","ru","Core")
assert(ib:find("BuildOneC:",1,true) and ib:find("job: BuildOneC, artifacts: true",1,true))
assert(ib:find("junit-*.xml",1,true) and not ib:find("OpiBaseUpdate",1,true))
assert(not ib:find("BuildOInt",1,true) and not ib:find("OPI_OS_ROOT",1,true))
local ibmongo=render("tests","1c_linux","en","MongoDB")
assert(ibmongo:find("OPI_LIBRARY=Core probe-onec test",1,true)<ibmongo:find("fixtures.py MongoDB mongodb",1,true))
assert(ibmongo:find("OPI_LIBRARY=MongoDB probe-onec test",1,true)<ibmongo:find("fixtures.py --restore",1,true))
assert(not ibmongo:find("run-tests.lua",1,true))
assert(render("tests","1c_linux","ru","all"):find("OPI_LIBRARY=Tar probe-onec test",1,true))
assert(not pcall(render,"tests","1c_linux","ru","Core",{BRANCH="alpaca/1"}))
for _,suite in ipairs({"os_linux","1c_linux"}) do
    local pin={BRANCH="alpaca/138",CANDIDATE_REVISION=string.rep("a",40),RELEASE_JOB="0"}
    local isolated=render("branch_check",suite,"ru","MongoDB",pin)
    assert(isolated:find("fixtures.py MongoDB mongodb",1,true))
    local _,count=isolated:gsub("environment: null","")
    assert(count==2)
    assert(not pcall(render,"branch_check",suite,"ru","Telegram",pin))
    assert(not pcall(render,"branch_check",suite,"ru","Core",{BRANCH="alpaca/138",RELEASE_JOB="0"}))
end
local linux=render("tests","os_linux","ru","MongoDB")
assert(linux:find("tags: [opi-linux]",1,true))
assert(linux:find("PrepareTests:",1,true)<linux:find("  services:",1,true))
assert(linux:find("fixtures.py MongoDB mongodb",1,true))
assert(linux:find("OINT_TESTS_LOCALHOST=mongodb OPI_LIBRARY=MongoDB",1,true))
assert(not render("tests","os_linux","ru","Core"):find("  services:",1,true))
assert(render("tests","os_linux","en","all"):find("fixtures.py MongoDB mongodb",1,true))
for _,suite in ipairs({"1c_linux","os_linux"}) do
    local group=render("tests",suite,"en","services")
    assert(group:find('OPI_SERVICE_SUITES: "Core,MongoDB"',1,true))
    assert(group:find("fixtures.py MongoDB mongodb",1,true) and not group:find("OPI_LIBRARY=Tar",1,true))
    assert(not pcall(render,"tests",suite,"ru","services",{catalog='{"Missing":{}}'}))
end
assert(not pcall(render,"tests","1c","ru","services"))
local shared=render("tests","os_linux","ru","all",{catalog=[[
{"SSH":{"service":{"name":"files","alias":"files"}},
 "SFTP":{"service":{"name":"files","alias":"files"}},
 "MySQL":{"service":{"name":"mysql","alias":"mysql"},"extra":[{"name":"proxy","alias":"sql"}]}}
]]})
local _,files=shared:gsub('"alias":"files"','')
local _,resets=shared:gsub('fixtures.py %-%-restore','')
assert(files==1 and resets==3 and shared:find('"alias":"sql"',1,true))
assert(not pcall(render,"tests","os_linux","ru","all",{catalog=[[
{"SSH":{"service":{"name":"ssh","alias":"files"}},
 "SFTP":{"service":{"name":"sftp","alias":"files"}}}
]]}))
assert(linux:find("job: BuildOInt, artifacts: true",1,true))
assert(linux:find("linux-package.lua build",1,true)<linux:find("linux-package.lua prepare",1,true))
assert(linux:find("OPI_LIBRARY=Core",1,true)<linux:find("OPI_LIBRARY=MongoDB",1,true))
assert(not linux:find("Set-Location",1,true) and not linux:find("SaveTestData",1,true))
assert(not pcall(render,"tests","os_linux","ru","MongoDB",{CANDIDATE_COMPONENTS="mongodb"}))
local candidate=render("tests","1c","ru","MongoDB",{CANDIDATE_COMPONENTS="mongodb",RELEASE_JOB="0"})
assert(candidate:find("OpiBaseUpdate:",1,true))
local count=graph("os","ru")
assert(graph("1c","en")>2)
local root=O.read(".gitlab-ci.yml")
for _,mode in ipairs({"agent","agent-check","discussion","triage","release-step"}) do
    assert(not pcall(render,mode,"os","ru","Core"),mode)
end
for _,mode in ipairs({"check","build","package","tests","sonar","publish","stable","generate","docs","edt"}) do
    local yaml=render(mode,"os","ru","Core")
    assert(not yaml:find("opi-agents",1,true) and not yaml:find("ci/alpaca/",1,true),mode)
end
assert(not root:find("main/alpaca",1,true) and not root:find("opi-agents",1,true))
local planning=assert(root:match("\nPlan:\n(.-)\n%.run:"))
assert(planning:find("tags: [opi-linux]",1,true) and planning:find("image: opi-runtime:local",1,true))
assert(root:find("ConfirmRelease:.-when: manual.-allow_failure: false"))

-- Plan runs on protected main: a library that exists only on BRANCH must be read from that catalog.
local branchCalls={}
local branchYaml=render("tests","os","ru","Core",{BRANCH="alpaca/136",GITLAB_CI="true",calls=branchCalls})
assert(branchYaml:find("os_ru_Core:",1,true))
assert(branchCalls[1]=="git check-ref-format --branch alpaca/136")
assert(branchCalls[2]=="git fetch --no-tags --depth=1 origin +refs/heads/alpaca/136:refs/remotes/origin/alpaca/136")
assert(branchCalls[3]=="git checkout origin/alpaca/136 -- service/yaxunit_conf")
local mainCalls={}
render("tests","os","ru","Core",{BRANCH="main",GITLAB_CI="true",calls=mainCalls})
assert(#mainCalls==0)
local localCalls={}
render("tests","os","ru","Core",{BRANCH="alpaca/136",calls=localCalls})
assert(#localCalls==0)
assert(not pcall(render,"tests","os","ru","Core",{BRANCH="../main",GITLAB_CI="true",calls={}}))

-- Exercise job commands without touching packages, Docker or real data.
local function installs(suite,lib,job,language,reject)
    local vars={TEST_SUITE=suite,TEST_LANGUAGE=language or "ru",OPI_LIBRARY=lib,RELEASE_JOB=job or "1",
        OPI_OS_ROOT="sandbox",CI_JOB_ID="123",CI_PIPELINE_ID="45",CI_PROJECT_DIR="slot"}
    local writes,verified,builds=0,0,0
    local function command(line)
        if line:find("opm build",1,true) then
            assert(job=="0","Release test rebuilt the library")
            builds=builds+1
        end
        if line:find("release_guard.py test",1,true) then
            assert(writes==verified)
            if verified==0 then
                assert(line:match("/oint%-%d+%.%d+%.%d+_"..vars.TEST_LANGUAGE.."%.ospx$"),line)
            end
            if reject then return 1 end
            verified=verified+1
        end
        if suite=="os_linux" then
            assert(not line:find("opm build",1,true))
            if line:find("opm install",1,true) then assert(line:find("linux-package/oint-",1,true)) end
        end
        if line:find("opm install",1,true) then
            writes=writes+1
            if suite~="os_linux" then assert(verified+builds==writes) end
        end
        return 0
    end
    local mock=setmetatable({
        env=function(k) return vars[k] or "" end, isfile=function() return true end,
        windows=suite~="os_linux",cwd=function() return "checkout" end,
        read=function(path) if path==".git/opi-tests-ready" then return "45" end return O.read(path) end,
        exec=command,run=function(args) return command(table.concat(args," ")) end,
        write=function(path) assert(path:match("^slot"),path) end
    },{__index=O})
    local script=assert(loadfile("ci/lua/run-tests.lua"))
    setfenv(script,setmetatable({
        os={rename=function() return true end,remove=function() return true end},
        dofile=function(path) if path=="ci/lib/os.lua" then return mock end return dofile(path) end
    },{__index=_G}))
    script()
    return writes
end
assert(installs("os_linux","Core")==1 and installs("os_linux","Tar")==0)
assert(installs("os","Core")==1 and installs("cli","Core")==2)
assert(installs("os","Tar")==0 and installs("cli","Tar")==0)
assert(installs("os_deb","Tar")==1 and installs("cli_rpm","Tar")==1)
assert(installs("os","Core","0")==1 and installs("os_deb","Tar","0")==1)
assert(installs("os_rpm","Core","1","en")==1 and installs("cli","Core","1","en")==2)
for _,suite in ipairs({"os","os_deb","os_rpm","cli","cli_deb","cli_rpm"}) do
    assert(not pcall(installs,suite,"Core","1","ru",true))
end
print("Parallel test graphs and installation checks passed: "..count.." libraries")
