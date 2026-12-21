-- In-memory GitLab, runner and HTTP fixtures. No external requests.
local A=dofile("ci/alpaca/lib/alpaca.lua")
local files={}
A.out="out"
A.atomic=function(k,v) files[k]=v end
A.read=function(k) return files[k] end
local function methods(name)
    local chunk=assert(loadfile("ci/alpaca/mcp/methods/"..name..".lua"))
    setfenv(chunk,setmetatable({dofile=function(path)
        if path:match("/alpaca.lua$") then return A end
        return dofile(path)
    end},{__index=_G}))
    return chunk()
end
local report,compare
for _,tool in ipairs(methods("source")) do
    if tool.name=="gitlab_report" then report=tool.call end
    if tool.name=="compare_failures" then compare=tool.call end
end
local probe=methods("probe")
local sha=string.rep("a",40)
local G={}
function G.api(path)
    if path:find("/merge_requests/",1,true) then return {{sha=sha,id=42}} end
    if path=="/jobs/19/trace" then return [=[ОШИБКА: Тест: <GMax_Аккаунт>
Сообщение: проверяемое значение (notAuthorized) РАВНО (authorized).
ОШИБКА: Тест: <Other>
Сообщение: {"stateInstance":"notAuthorized","code":403,"error":"invalid_grant","message":"secret","unknown":"secret"}
ОШИБКА: Тест: <Other>
Сообщение: HTTP/1.1 429 secret
]=] end
    if path:find("test_report") then error("secret") end
    return {ref="alpaca/124",status="failed",sha=sha}
end
function G.list(path)
    if path:find("/jobs") then return {{id=19,name="os_ru_GreenMax",status="failed"},{id=191,name="Other",status="failed"}} end
    return {}
end
local refs=dofile(A.lib.."/gitlab-reports.lua")(A,G,{body=""},{number=5,headRefOid=sha},nil,true)
files["out/report-refs.txt"]=table.concat(refs,"\n")
assert(report({})=="pipeline#42")
for _,v in ipairs({"42","#42","pipeline #42","pipeline#42","http://localhost/-/pipelines/42","alpaca/124",sha,"AAAAAAA"}) do
    local result=assert(report({ref=v,text="#19"}))
    for _,s in ipairs({"notAuthorized","code=403","error=invalid_grant","HTTP 429"}) do assert(result:find(s,1,true),s) end
    assert(not result:find("secret") and not result:find("#191") and not result:find("unknown"))
end
assert(not report({ref="43"}))
files["out/report-refs.txt"]="pipeline#42\npipeline#43"
files["out/report-2.txt"]="pipeline#43\nfailed "..sha.." alpaca/124\nos_ru_HTTP #1912 failed script_failure | HTTP_УстановитьПараметрыURL"
assert(report({ref=sha}):find("pipeline#42, pipeline#43",1,true))
assert(compare({left=19,right=191}):find("Недостаточно",1,true))
files["out/report-2.txt"]=files["out/report-2.txt"].."\n"..report({ref="42",text="#19"}):gsub("#19 ","#23 ")
assert(compare({left=19,right=23}):find("Оба | GMax_Аккаунт",1,true))
local calls=0
A.capture=function(args)
    assert(args[#args]=="https://bin.openintegrations.dev/get?param1=text&param2=10")
    calls=calls+1
    return '{"url":"https,https://bin.openintegrations.dev/get?param1=text&param2=10","args":{"param1":"text","param2":"10"},"headers":"secret"}|200',0
end
ALPACA_SESSION.ALPACA_RUN="fixture"
ALPACA_SESSION.ALPACA_AGENT="nikita"
ALPACA_SESSION.ALPACA_MODE="pipelines"
assert(not probe.call({}))
files["out/triage.txt"]="team"
assert(not probe.call({url="untrusted"}))
local result=probe.call({})
assert(result:find("https,https://",1,true) and not result:find("secret"))
assert(probe.call({})==result and calls==1)
local R=dofile(A.lib.."/results.lua")(A)
R.record("say","@VitalyTheAlpaca fix","team")
R.record("say","evidence","user")
assert(R.read("fixture").audience=="team")
A.agents=function()return {{login="VitalyTheAlpaca"}} end
R.export("fixture","nikita","pipelines",A.session("ALPACA_HEAD"),true)
local queue=A.json.decode(files["out/messages.json"])
assert(#queue==2 and queue[1].target=="internal" and queue[2].target=="internal")
assert(A.mentions_agent(files["out/comment.md"]) and not files["out/issue-reply.md"])
print("Alpaca diagnostics passed")
