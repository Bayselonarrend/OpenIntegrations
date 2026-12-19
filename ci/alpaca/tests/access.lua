-- Run with lua ci/alpaca/tests/access.lua. No network or filesystem mutations.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local M = dofile(A.lib .. "/maintenance.lua")(A)
local R = dofile(A.lib .. "/reports.lua")(A)
local policy = dofile(A.lib .. "/results.lua")(A)
local n = 0
local function check(value)
    n = n+1
    assert(value, "access check " .. n)
end
local now = os.time()
local owner = {username="bayselonarrend", id=1}
local node = {id=123, user=owner, created_at=os.date("!%Y-%m-%dT%H:%M:%SZ", now),
    body="@NikitaTheAlpaca /admin Проверь службу"}
node.updated_at=node.created_at
local G=dofile(A.lib.."/gitlab.lua")(A)
G.notes=function()return {node} end
G.list=function()return {} end
local T=dofile(A.lib.."/targets.lua")(A)
local original=node.body
node.body="SourceCraft · **bayselonarrend** · 2026-12-19T13:00:00.123Z\n\n"..original.."\n\n<!-- opi-sync:"..string.rep("a",32).." -->"
check(T.tail(144,0)[1].login=="bayselonarrend")
check(not M.task(T.tail(144,0)[1],now))
node.user={id=9,username="SourceCraftUser"}
check(#T.tail(144,0)==0)
node.user=owner
node.body=original
local function imported(name,text,at)
    node.body="[GitHub](https://github.com/Bayselonarrend/OpenIntegrations/issues/140#issuecomment-123) · **"
        ..name.."** · "..(at or "2026-12-18T13:00:00Z").."\n\n"..text.."\n\n<!-- opi-sync:"..string.rep("a",32).." -->"
    return T.tail(144,0)[1]
end
node.user={id=10,username="OpiSync"}
local mention="@VitalyTheAlpaca test"
local stamp=imported("Bayselonarrend",mention)
local vitaly=A.agent("vitaly")
check(stamp.login=="bayselonarrend" and stamp.body==mention and stamp.ownerId==10)
check(A.wakes(vitaly,stamp,nil,A.latest_directive({stamp},vitaly)))
check(#T.tail(144,42)==1)
check(not M.task(imported("Bayselonarrend",original),now))
check(not imported("visitor",mention))
check(not imported("Bayselonarrend",mention,"2026-12-16T08:52:23Z"))
node.updated_at="edited"
check(not imported("Bayselonarrend",mention))
node.updated_at=node.created_at
node.user=owner
check(imported("Bayselonarrend",mention).login=="bayselonarrend")
check(not M.task(imported("Bayselonarrend",original),now))
node.user={id=8,username="GitHubUser"}
check(not imported("Bayselonarrend",mention))
node.user={id=6,username="RuslanTheAlpaca"}
check(imported("RuslanTheAlpaca",mention).login=="RuslanTheAlpaca")
check(not imported("Bayselonarrend",mention))
node.user=owner
node.body=original.." <!-- opi-sync:hidden -->"
check(#T.tail(144,0)==0)
node.body=original
owner.id=8
check(#T.tail(144,0)==0)
owner.id=1
for _, fetch in ipairs({T.tail,T.stamps}) do
    local item = fetch(144,0)[1]
    check(M.task(item,now)=="Проверь службу")
    check(not M.task(item,now+86401))
    for k,v in pairs({login="visitor", ownerId=77, unedited=false, kind="job", eyes={"NikitaTheAlpaca"}}) do
        local was=item[k]; item[k]=v; check(not M.task(item,now)); item[k]=was
    end
    for _,body in ipairs({"> @NikitaTheAlpaca /admin text","@NikitaTheAlpaca /admin",
        "@NikitaTheAlpaca /administrator text","@NikitaTheAlpaca test","@NikitaTheAlpaca /admin   "}) do
        item.body=body
        check(not M.task(item,now))
    end
end
for agent,mode in pairs({ksenia="analyze",polina="confirm",nikita="pipelines",vitaly="edit",ruslan="review"}) do
    check(policy.permits(agent,mode,"jenkins_report"))
end
check(not policy.permits("nikita","maintenance","open_pr"))
check(not policy.permits("nikita","maintenance","say"))
check(not policy.permits("ksenia","maintenance","jenkins_report"))
local job = "OPITest/OpiFullTest/Opi1cWinRu"
local refs = R.references(job .. " №1", "OpiFullTest/job/Opi1cWinRu/1",
    "https://example.invalid/job/OPITest/job/OpiSplitTests/job/VK/job/OpiOsWinRu/23/console")
check(#refs==2 and refs[1]==job.."#1" and refs[2]=="OPITest/OpiSplitTests/VK/OpiOsWinRu#23")
check(#R.references("BigFloppa #1 BigFloppa #2 BigFloppa #3 BigFloppa #4 BigFloppa #5")==4)
for _,bad in ipairs({"../jobs","OPITest/OpiSplitTests/../OpiOsWinRu", "Other/Job", "Alpaca/Nikita/AlpacaAdmin",job.."/log"}) do
    check(not R.valid(bad,1))
end
for _,bad in ipairs({"0","lastBuild","1.0", "../1","2/3", "2\n","1234567890"}) do check(not R.valid(job,bad)) end
local report = R.summary(([[
"Стек": "OPIt_VK.Модуль(425) <html><title>405 Not Allowed</title> client_secret"
"Сообщение": "secret@example.org"
"ПолноеИмяМетода": "OPIt_VK.ВК_СоздатьПост",
"Стек": "OPIt_GRPC.Модуль(683) Поле объекта недоступно для записи (Метаданные)"
"ПолноеИмяМетода": "OPIt_GRPC.GR_Тест",
"ПолноеИмяМетода": "OPIt_GRPC.GR_Другой",
Finished: FAILURE
]]):gmatch("[^\n]+"))
for _,s in ipairs({"status=FAILURE","methods=3","errorRecords=2","OPIt_VK:425","HTTP 405","read-only property","OPIt_GRPC:683"}) do
    check(report:find(s,1,true))
end
check(not report:find("secret"))
-- Exercise the admin entry point with a fresh GitLab read and durable claim.
local load = dofile
local vars = {JOB_NAME="Alpaca/Nikita/AlpacaAdmin", COMMENT="i144_123", ALPACA_ISSUE="144", T3CODE_HOME="mock"}
local claimed, sent, task = false, false, nil
A.env = function(k) return vars[k] or "" end
A.agents = function() return {{id="nikita",login="NikitaTheAlpaca",reactTo={"bayselonarrend"}}} end
G.view=function()return {state="OPEN"} end
G.api=function(path,method,body)
    check(path=="/issues/144/notes/123/award_emoji" and method=="POST" and body.name=="eyes")
    sent=true
end
A.mkdirs=function() end
A.exec = function(command)
    check(command:find("admin-claims",1,true))
    if claimed then return 1 end
    claimed = true
    return 0
end
A.write = function(path,body)
    if path:find("task.md",1,true) then task=body end
end
dofile = function(path)
    if path == "ci/alpaca/lib/alpaca.lua" then return A end
    return load(path)
end
local function prepare() return pcall(load,"ci/alpaca/prepare-maintenance.lua") end
vars.COMMENT="other"
check(not prepare() and not claimed)
vars.COMMENT="i144_123"
node.updated_at="edited"
check(not prepare() and not claimed)
node.updated_at=node.created_at
local ok,err=prepare()
assert(ok,err)
check(sent and claimed and task:find("Проверь службу",1,true))
check(not prepare())
dofile=load
print("Alpaca access checks passed: " .. n)
