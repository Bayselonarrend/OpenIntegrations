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
local owner = {login="Bayselonarrend", databaseId=105596284}
local node = {id="IC_abc123", author=owner, lastEditedAt=A.json.null, createdAt=os.date("!%Y-%m-%dT%H:%M:%SZ", now),
    body="@NikitaTheAlpaca /admin Проверь службу"}
local data = {repository={issue={comments={nodes={node}, pageInfo={hasNextPage=false,hasPreviousPage=false}}}}}
local query
A.mkdirs = function() end
A.write = function(_, raw) query = A.json.decode(raw).query end
A.capture = function()
    if query:find("comments(",1,true) then
        check(query:find("lastEditedAt",1,true) and query:find("databaseId",1,true))
        return A.json.encode({data=data}),0
    end
    return A.json.encode({data={repository={issue={}}}}),0
end
local T = dofile(A.lib .. "/targets.lua")(A)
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
-- Exercise the admin entry point with a fresh GitHub read and durable claim.
local load = dofile
local vars = {JOB_NAME="Alpaca/Nikita/AlpacaAdmin", COMMENT=node.id, ALPACA_ISSUE="144", T3CODE_HOME="mock"}
local claimed, sent, task = false, false, nil
A.env = function(k) return vars[k] or "" end
A.agents = function() return {{id="nikita",login="NikitaTheAlpaca",reactTo={"bayselonarrend"}}} end
local capture, write = A.capture, A.write
A.capture = function(argv)
    if argv[2]=="issue" then return "OPEN",0 end
    if query:find("addReaction",1,true) then sent = true; return '{"data":{}}',0 end
    return capture()
end
A.exec = function(command)
    check(command:find("admin-claims",1,true))
    if claimed then return 1 end
    claimed = true
    return 0
end
A.write = function(path,body)
    if path:find("gql.json",1,true) then write(path,body)
    elseif path:find("task.md",1,true) then task=body end
end
dofile = function(path)
    if path == "ci/alpaca/lib/alpaca.lua" then return A end
    return load(path)
end
local function prepare() return pcall(load,"ci/alpaca/prepare-maintenance.lua") end
vars.COMMENT="other"
check(not prepare() and not claimed)
vars.COMMENT=node.id
node.lastEditedAt=node.createdAt
check(not prepare() and not claimed)
node.lastEditedAt=A.json.null
local ok,err=prepare()
assert(ok,err)
check(sent and claimed and task:find("Проверь службу",1,true))
check(not prepare())
dofile=load
print("Alpaca access checks passed: " .. n)
