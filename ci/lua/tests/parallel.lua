-- Render both test graphs without creating any files or touching the stand.
local O=dofile("ci/lib/os.lua")
local function graph(verify,agent)
    local yaml
    local vars={OPI_MODE="tests",TEST_SUITE="os",TEST_LANGUAGE="ru",TEST_LIBRARY="all",VERIFY_ISSUE="65"}
    if verify then
        vars.OPI_MODE,vars.BRANCH,vars.ADDINS_BRANCH="agent","main","addins"
        vars.TEST_LIBRARY,vars.VERIFY_AGENT="Core",agent
    end
    local mock=setmetatable({
        env=function(k) return vars[k] or "" end,
        read=function(path) if path=="verification.txt" then return "os all" end return O.read(path) end,
        write=function(path,s) assert(path=="pipeline.yml");yaml=s end
    },{__index=O})
    local plan=assert(loadfile("ci/lua/plan.lua"))
    setfenv(plan,setmetatable({arg=verify and {"verify"} or {},
        dofile=function(path) if path=="ci/lib/os.lua" then return mock end return dofile(path) end
    },{__index=_G}))
    plan()
    local prefix="os_ru_"
    if verify then
        assert(yaml:find("os_en_Core:",1,true))
        for k,v in pairs({OPI_MODE="build",BRANCH="alpaca/65",ADDINS_BRANCH="addins-alpaca-65",
            ALPACA_LIGHT=tostring(agent=="vitaly"),SKIP_DB_UPDATE="true",TEST_LIBRARY="all"}) do
            assert(yaml:find('\n  '..k..': "'..v..'"',1,true),k)
        end
        local save=assert(yaml:match("SaveTestData:\n(.*)"))
        assert(yaml:find("reports: { dotenv: prepared.env }",1,true))
        assert(save:find("dependencies: [PrepareTests]",1,true) and save:find("$env:OPI_PREPARED",1,true))
        assert(save:find("opi-tests-ready",1,true)<save:find("Set-Location",1,true))
    else
        assert(not yaml:find("OPI_PREPARED",1,true))
    end
    local count=0
    for lib,stage in yaml:gmatch("\n"..prefix.."([%w_]+):\n  stage: (%w+)") do
        assert(stage==(lib=="Core" and "core" or "tests"),lib)
        count=count+1
    end
    assert(count>2 and not yaml:find("opi-test-data",1,true))
    assert(yaml:find("PrepareTests:\n  stage: test_setup",1,true))
    assert(yaml:find("default:\n  tags: [opi-build]",1,true))
    assert(yaml:find(".test_slot:\n  tags: [opi-tests]",1,true))
    assert(yaml:find("PrepareTests:\n  stage: test_setup\n  extends: .job\n"..(verify and "  dependencies: [Commit]\n" or "").."  tags: [opi-tests]",1,true))
    assert(yaml:find("GIT_STRATEGY: empty",1,true))
    assert(yaml:find("SaveTestData:\n  stage: save\n  extends: .test_slot\n  when: always",1,true))
    return count
end
local count=graph(false)
assert(graph(true,"vitaly")==count and graph(true,"polina")==count)

-- Server verification for one library: OneScript and 1C, RU and EN, one SQLite save.
local function server_graph()
    local yaml
    local vars={VERIFY_ISSUE="65"}
    local mock=setmetatable({
        env=function(k) return vars[k] or "" end,
        read=function(path) if path=="verification.txt" then return "1c Tar" end return O.read(path) end,
        write=function(path,s) assert(path=="pipeline.yml");yaml=s end
    },{__index=O})
    local plan=assert(loadfile("ci/lua/plan.lua"))
    setfenv(plan,setmetatable({arg={"verify"},
        dofile=function(path) if path=="ci/lib/os.lua" then return mock end return dofile(path) end
    },{__index=_G}))
    plan()
    local batches={
        {"os_ru_","core","tests"},
        {"os_en_","core_en","tests_en"},
        {"server_ru_","server_ru_core","server_ru"},
        {"server_en_","server_en_core","server_en"}
    }
    for _,batch in ipairs(batches) do
        local prefix,core,tests=batch[1],batch[2],batch[3]
        local seen={}
        for lib,stage in yaml:gmatch("\n"..prefix.."([%w_]+):\n  stage: ([%w_]+)") do
            assert(lib=="Core" or lib=="Tar",prefix..lib)
            assert(stage==(lib=="Core" and core or tests),prefix..lib)
            seen[lib]=true
        end
        assert(seen.Core and seen.Tar,prefix)
    end
    assert(yaml:find("PrepareTests:\n  stage: test_setup",1,true))
    assert(yaml:find("OpiBaseUpdate:",1,true))
    assert(yaml:find('TEST_SUITE: "1c"',1,true) and yaml:find('TEST_LIBRARY: "Tar"',1,true))
    assert(select(2,yaml:gsub("\nSaveTestData:",""))==1)
    assert(yaml:find("SaveTestData:\n  stage: save\n  extends: .test_slot\n  when: always",1,true))
    assert(select(2,yaml:gsub("lua ci/lua/test%-data.lua save",""))==1)
end
server_graph()

-- Exercise job commands without touching packages, Docker or real data.
local function installs(suite,lib)
    local vars={TEST_SUITE=suite,TEST_LANGUAGE="ru",OPI_LIBRARY=lib,RELEASE_JOB="1",
        CI_JOB_ID="123",CI_PIPELINE_ID="45",CI_PROJECT_DIR="slot"}
    local writes=0
    local function command(line)
        if line:find("opm install",1,true) then writes=writes+1 end
        return 0
    end
    local mock=setmetatable({
        env=function(k) return vars[k] or "" end, isfile=function() return true end,
        cwd=function() return "checkout" end,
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
assert(installs("os","Core")==1 and installs("cli","Core")==2)
assert(installs("os","Tar")==0 and installs("cli","Tar")==0)
assert(installs("os_deb","Tar")==1 and installs("cli_rpm","Tar")==1)
print("Parallel test graphs and installation checks passed: "..count.." libraries")
