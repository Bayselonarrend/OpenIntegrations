-- Executed inside the disposable, networkless Lua container only.
-- The protected caller supplies anonymized cases and source as data on stdin.
local files,cases=...
local json=assert(loadstring(files["ci/alpaca/lib/json.lua"]))()
local A={lib="ci/alpaca/lib",out="out",json=json,trusted=function()return true end,
    clip=function(v,n)return v:sub(1,n)end,read=function(path)return files[path]end}
local function loadModule(path)
    local chunk=assert(loadstring(assert(files[path],path)))
    setfenv(chunk,{dofile=loadModule,assert=assert,error=error,pairs=pairs,ipairs=ipairs,type=type,
        tostring=tostring,tonumber=tonumber,pcall=pcall,next=next,string=string,math=math,table=table})
    return chunk()
end
local parse=loadModule(A.lib.."/gitlab-reports.lua")
for _,case in ipairs(json.decode(cases)) do
    local body
    A.atomic=function(_,text)body=text end
    local G={}
    function G.api(path)
        if path=="/jobs/"..case.id.."/trace" then return case.trace end
        return {status="failed",sha=string.rep("a",40),ref="main"}
    end
    function G.list(path)
        if path:match("/jobs$") then return {{id=case.id,name=case.name,status="failed"}} end
        return {}
    end
    parse(A,G,{body="pipeline #1 job #"..case.id},nil,nil,true)
    assert(body and not body:find("PRIVATE_CANARY",1,true))
    for method,summary in pairs(case.expected) do
        local found=false
        for line in body:gmatch("[^\r\n]+") do
            if line:find(method.." (",1,true) and line:find(" failed",1,true) then
                for part in summary:gmatch("[^, ]+") do assert(line:find(part,1,true)) end
                found=true
            end
        end
        assert(found)
    end
end
