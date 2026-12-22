-- Render the test graph without creating any files or touching the stand.
local O=dofile("ci/lib/os.lua")
local function render(mode,suite,language,library)
    local yaml
    local vars={OPI_MODE=mode,TEST_SUITE=suite,TEST_LANGUAGE=language,TEST_LIBRARY=library,BRANCH="main",ADDINS_BRANCH="addins",RELEASE_JOB="1"}
    local mock=setmetatable({
        env=function(k) return vars[k] or "" end,
        write=function(path,s) assert(path=="pipeline.yml");yaml=s end
    },{__index=O})
    local plan=assert(loadfile("ci/lua/plan.lua"))
    setfenv(plan,setmetatable({arg={},
        dofile=function(path) if path=="ci/lib/os.lua" then return mock end return dofile(path) end
    },{__index=_G}))
    plan()
    return assert(yaml)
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
assert(root:find("ConfirmRelease:.-when: manual.-allow_failure: false"))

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
