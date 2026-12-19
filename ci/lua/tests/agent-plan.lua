-- Render simulated triggers only. Do not read or react to live comments.
local real=dofile
local O=real("ci/lib/os.lua")
local plan=assert(loadfile("ci/lua/plan.lua"))
local files={}
local function mock(path)
    if path=="ci/lib/os.lua" then
        return setmetatable({
            env=function(k) return k=="OPI_MODE" and "agents" or "" end,
            isfile=function(path) return files[path]~=nil end,
            read=function(path) return files[path] or O.read(path) end,
            run=function(args) assert(args[2]=="ci/alpaca/watch.lua");return 0 end
        },{__index=O})
    end
    if path=="ci/alpaca/lib/alpaca.lua" then
        local A=real(path)
        for _,a in ipairs(A.agents()) do
            local reason=({ruslan="review",nikita="maintenance\ncomment=i65_123"})[a.id] or "comments"
            files[A.out.."/trigger-"..a.id..".properties"]="issue=65\nreason="..reason
        end
        return A
    end
    if path=="ci/lua/agent-plan.lua" then
        local script=assert(loadfile(path))
        setfenv(script,getfenv(plan))
        return script()
    end
    return real(path)
end
setfenv(plan,setmetatable({dofile=mock},{__index=_G}))
assert(not O.isfile("pipeline.yml"))
plan()
local yaml=O.read("pipeline.yml")
assert(yaml:find("Verify_vitaly:") and yaml:find("Build_polina:"))
assert(yaml:find('COMMENT: "i65_123"') and yaml:find("GIT_STRATEGY: clone"))
if arg[1]~="lint" then os.remove("pipeline.yml") end
print("Agent plan checks passed")
