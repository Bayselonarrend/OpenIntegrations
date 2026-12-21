-- Render each profile without reading live issues or writing a pipeline artifact.
local real=dofile
local O=real("ci/lib/os.lua")
local A=real("ci/alpaca/lib/alpaca.lua")
local function render(id,note,check)
    local vars={OPI_MODE=check and "agent-check" or "agent",SELECTED_AGENT=id,
        MAINTENANCE_NOTE=note or "",CHECK_ISSUE="65"}
    local yaml
    local function mock(path)
        if path~="ci/lib/os.lua" then return real(path) end
        return setmetatable({
            env=function(k) return vars[k] or "" end,
            write=function(path,text) assert(path=="pipeline.yml");yaml=text end,
            run=function() error("Unexpected scan") end
        },{__index=O})
    end
    local plan=assert(loadfile("ci/lua/plan.lua"))
    setfenv(plan,setmetatable({dofile=mock},{__index=_G}))
    plan()
    return assert(yaml)
end
for _,agent in ipairs(A.agents()) do
    local id=agent.id
    local yaml=render(id)
    assert(yaml:find("tags: [opi-agents]",1,true))
    assert(yaml:find("on_new_commit: none",1,true))
    assert(yaml:find("Alpaca_"..id..":") and not yaml:find("Idle:"))
    assert(select(2,yaml:gsub("Alpaca_%a+:",""))==1)
    if id=="polina" or id=="vitaly" then
        assert(yaml:find("Verify_"..id..":") and not yaml:find("Build_"..id..":") and not yaml:find("Finish_"..id..":"))
    else
        assert(not yaml:find("opi-windows-stand",1,true))
    end
    assert(render(id,"",true):find("alpaca-watch",1,true))
end
assert(render("nikita","i65_123"):find('COMMENT: "i65_123"'))
assert(not pcall(render,"nikita","i66_123"))
assert(not pcall(render,"polina","i65_123"))
assert(not pcall(render,"all"))
assert(not pcall(render,"unknown"))
assert(select(2,render("all","",true):gsub("Alpaca_%a+:",""))==5)
local root=assert(io.open(".gitlab-ci.yml")):read("*a"):gsub("\r\n","\n")
assert(root:find("AlpacaWatch:\n  stage: plan\n  tags: [opi-control]",1,true))
assert(root:find("AlpacaWrite:",1,true) and root:find('$SELECTED_AGENT == "vitaly"',1,true))
assert(root:find("extends: .stand",1,true) and not root:find("AlpacaWrite:\n  extends: .stand",1,true))
assert(root:find("Collect_vitaly:",1,true) and root:find("Build_vitaly:",1,true) and root:find("Finish_vitaly:",1,true))
assert(root:find("Collect_polina:",1,true) and root:find("Build_polina:",1,true) and root:find("Finish_polina:",1,true))
assert(root:find("resource_group: opi-windows-stand",1,true))
local bridge=assert(root:match("\n%.agent_build:\n(.-)\nBuild_vitaly:"))
assert(bridge:find("forward:\n      yaml_variables: false\n      pipeline_variables: false",1,true))
for _,id in ipairs({"vitaly","polina"}) do
    assert(root:find("Build_"..id..":\n  extends: .agent_build",1,true))
end
-- Exercise dispatch without calling GitLab or reading a real token.
local function scan(trigger,status,release)
    local env={OPI_MODE="agents",CI_JOB_NAME="AlpacaWatch",CI_COMMIT_BRANCH="main",
        CI_COMMIT_REF_PROTECTED="true",CI_PROJECT_ID="1",CI_JOB_TOKEN="test-secret",CI_API_V4_URL="local"}
    local calls=0
    local function mock(path)
        if path=="ci/alpaca/lib/gitlab.lua" then
            return function() return {api=function()
                return {{name="Alpaca · nikita · #65 · agent",status=status,id=999}}
            end} end
        end
        if path~="ci/lib/os.lua" then return real(path) end
        return setmetatable({
            env=function(k) return env[k] or "" end,
            run=function(args) assert(args[2]=="ci/alpaca/watch.lua");return 0 end,
            isfile=function(path) return trigger and path:find(release and "release-trigger" or "trigger-nikita",1,true) end,
            read=function() return trigger end,
            capture=function(args)
                local line=table.concat(args," ")
                assert(not line:find("test-secret",1,true))
                local expected=release and {"mode]=release-step","release_version]=2.4.0"}
                    or {"mode]=agent","agent]=nikita","issue]=65","maintenance_note]=i65_123"}
                for _,key in ipairs(expected) do
                    assert(line:find(key,1,true))
                end
                calls=calls+1
                return '{"id":123}',0
            end
        },{__index=O})
    end
    local script=assert(loadfile("ci/lua/dispatch.lua"))
    setfenv(script,setmetatable({dofile=mock,print=function() end},{__index=_G}))
    script()
    return calls
end
local trigger="issue=65\nreason=maintenance\ncomment=i65_123"
assert(scan(nil)==0)
assert(scan("version=2.4.0\r\n",nil,true)==1)
assert(not pcall(scan,"version=bad",nil,true))
assert(scan(trigger,"waiting_for_resource")==0)
assert(scan(trigger,"success")==1)
assert(not pcall(scan,trigger:gsub("i65","i66"),"success"))
print("Agent plan and dispatch checks passed")
