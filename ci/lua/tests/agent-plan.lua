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
    assert(yaml:find("Alpaca_"..id..":") and not yaml:find("Idle:"))
    assert(select(2,yaml:gsub("Alpaca_%a+:",""))==1)
    if id=="polina" or id=="vitaly" then assert(yaml:find("Build_"..id..":")) end
    assert(render(id,"",true):find("alpaca-watch",1,true))
end
assert(render("nikita","i65_123"):find('COMMENT: "i65_123"'))
assert(not pcall(render,"nikita","i66_123"))
assert(not pcall(render,"polina","i65_123"))
assert(not pcall(render,"all"))
assert(not pcall(render,"unknown"))
assert(select(2,render("all","",true):gsub("Alpaca_%a+:",""))==5)
print("Agent plan checks passed")
