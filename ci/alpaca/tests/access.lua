-- Run with lua ci/alpaca/tests/access.lua. No network or filesystem mutations.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local M = dofile(A.lib .. "/maintenance.lua")(A)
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
    check(policy.permits(agent,mode,"gitlab_report"))
end
check(not policy.permits("nikita","maintenance","open_pr"))
check(not policy.permits("nikita","maintenance","say"))
check(not policy.permits("ksenia","maintenance","gitlab_report"))
local reports,reads={},{}
local buildReport=dofile(A.lib.."/gitlab-reports.lua")
local function render(diagnose,missing)
    local refs=buildReport({
        atomic=function(path,text) reports[path]=text end,out="out",trusted=A.trusted,clip=A.clip
    },{
        api=function(path,method,payload,allow404,asText)
            if path=="/pipelines/42" then return {status="failed",sha="abc"} end
            if asText then
                reads[#reads+1]=path
                if missing then error("secret") end
                return [=[2026-12-21T00:00:00.000Z 01O stack / Метод Проверка_HTTP_УстановитьПараметрыURL / Строка 11291
ОШИБКА: Тест: <HTTP_Инициализация>
Сообщение: [Failed] Ожидали, что проверяемое значение (https,https://example.test/?token=secret) РАВНО (https://example.test/?token=secret).
 -> HTTP_УстановитьПараметрыURL (317), /work/OPIt_HTTP.os
{Модуль /secret/OPI_HTTP.os / Error in line: 1460 / Invalid type of argument}
ОШИБКА: Тест: <HTTP_Другое>
Сообщение: password=secret
ОШИБКА: Тест: <HTTP_Следующее>
Сообщение: secret
]=]
            end
            assert(path=="/pipelines/42/test_report")
            return {test_suites={{name="HTTP",test_cases={{status="failed",name="JUnit"}}}}}
        end,
        list=function(path)
            if path=="/pipelines/42/jobs" then return {
                {id=3,status="failed",name="os_ru_Other"},
                {id=2,status="failed",name="os_deb_ru_HTTP",trace="secret"}} end
            return {}
        end
    },{body="pipeline #42 /-/pipelines/42 job #2"},nil,nil,diagnose)
    check(#refs==1 and refs[1]=="pipeline#42")
    local report=reports["out/report-1.txt"]
    check(report:find("HTTP / JUnit",1,true) and not report:find("secret"))
    return report
end
check(render(false):find("os_deb_ru_HTTP #2 failed") and #reads==0)
local report=render(true)
check(#reads==1 and reads[1]=="/jobs/2/trace")
check(report:find("HTTP_Инициализация | HTTP_УстановитьПараметрыURL (317) | Проверка_HTTP_УстановитьПараметрыURL (11291)",1,true))
check(report:find("получено https,https://…, ожидалось https://…",1,true) and not report:find("example.test",1,true))
check(report:find("Сообщение скрыто",1,true))
local _,count=report:gsub("OPI_HTTP%.os %(1460%) Invalid type of argument","")
check(count==1)
check(render(true,true):find("нет доступной диагностики",1,true))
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
do
    local A=dofile("ci/alpaca/lib/alpaca.lua")
    local G=dofile(A.lib.."/gitlab.lua")(A)
    local T=dofile(A.lib.."/targets.lua")(A)
    local agent=A.agent("polina")
    local function note(id,user,body)
        local at=string.format("2026-12-21T12:00:%02dZ",id)
        return {user=user,id=id,body=body,internal=true,created_at=at,updated_at=at}
    end
    local notes={note(1,owner,"@VitalyTheAlpaca fix")}
    local mr={}
    G.notes=function(pull) return pull and mr or notes end
    G.list=function()return {} end
    G.comment=function(pull,iid,body,internal)
        assert(not pull and internal and iid==144)
        notes[2]=note(2,{id=5,username=agent.login},body)
        return notes[2]
    end
    G.api=function()error("label unavailable")end
    local H=dofile(A.lib.."/human.lua")(A)
    H.pause(G,144,agent,"QR")
    local ready="@PolinaTheAlpaca готово"
    mr[1]=note(3,owner,ready)
    notes[3]=note(4,{id=4,username="NikitaTheAlpaca"},ready)
    notes[4]=note(5,owner,"пока ничего не делайте")
    check(not A.latest_directive(T.tail(144,7),agent))
    check(not A.latest_directive(T.stamps(144,7),vitaly))
    notes[4]=note(5,owner,"@PolinaTheAlpaca ещё не готово, причина на твоей стороне")
    local disagreed=T.stamps(144,7)
    check(disagreed.waiting and A.latest_directive(disagreed,agent).id=="i144_5")
    check(not A.latest_directive(disagreed,vitaly) and not disagreed.ready.deployment)
    notes[4]=note(5,owner,"@VitalyTheAlpaca исправь сам, QR тут ни при чём")
    local redirected=T.stamps(144,7)
    check(redirected.waiting and A.latest_directive(redirected,vitaly).id=="i144_5")
    check(not A.latest_directive(redirected,agent))
    notes[5]=note(6,owner,ready)
    notes[5].updated_at="edited"
    check(T.stamps(144,7).waiting)
    notes[5].updated_at=notes[5].created_at
    local resumed=T.stamps(144,7)
    local d=A.latest_directive(resumed,agent)
    check(d.resume=="i144_2" and A.wakes(agent,d,nil,d))
    check(not A.latest_directive(resumed,vitaly))
    notes[6]=note(7,notes[2].user,"<!-- alpaca-attempt: i144_6 -->\n<!-- alpaca-resume: i144_2 -->")
    check(A.latest_directive(T.stamps(144,7),agent).id=="i144_6")
    notes[5].updated_at="reaction"
    check(not T.stamps(144,7).waiting)
    notes[7]=note(8,owner,"@VitalyTheAlpaca продолжай")
    check(A.latest_directive(T.stamps(144,7),vitaly).id=="i144_8")

    -- Deployment confirmations resume the assigned tester only after merge.
    local nikita=A.agent("nikita")
    local bot={id=4,username=nikita.login}
    local paused
    notes,mr={},{}
    G.api=function(_,method,data)
        if method=="POST" then assert(data.name=="eyes");return end
        assert(method=="PUT")
        paused=data.add_labels=="waiting-for-human"
    end
    G.comment=function(pull,iid,body,internal)
        assert(not pull and internal and tostring(iid)=="144")
        notes[#notes+1]=note(#notes+1,bot,body)
        return notes[#notes]
    end
    H.deploy(G,144,nikita,"17","vitaly")
    check(paused and not A.mentioned(vitaly,notes[1].body))
    notes[2]=note(2,owner,"@VitalyTheAlpaca готово")
    check(A.latest_directive(T.stamps(144,0),vitaly).id=="i144_2")
    check(not T.stamps(144,0).ready.deployment)
    notes[2]=note(2,owner,"слияние ещё не делал")
    check(not A.latest_directive(T.stamps(144,0),vitaly))
    notes[3]=note(3,owner,"@NikitaTheAlpaca готово")
    local state="opened"
    local env={api=function(path)
        assert(path=="/merge_requests/17")
        return {state=state,source_branch="alpaca/144",target_branch="main",merged_at="2026-12-21T12:00:06Z",merge_user=owner}
    end}
    A.env=function(k)return ({GITLAB_CI="true",ALPACA_AGENT="nikita",ALPACA_ISSUE="144"})[k] or "" end
    A.read=function()return nil end
    local function release()
        local script=assert(loadfile("ci/alpaca/react-eyes.lua"))
        setfenv(script,setmetatable({arg={[0]="ci/alpaca/react-eyes.lua"},
            os={exit=function(code)error(code,0)end},dofile=function(path)
                if path:match("/alpaca.lua$") then return A end
                if path:match("/gitlab.lua$") then return function(_,stand)return stand and env or G end end
                return dofile(path)
            end},{__index=_G}))
        local ok,code=pcall(script)
        assert(not ok and code==2,tostring(code))
    end
    release()
    check(paused and #notes==4 and not T.stamps(144,0).ready)
    state="merged"
    check(not A.latest_directive(T.stamps(144,0),vitaly))
    notes[5]=note(5,owner,"@NikitaTheAlpaca готово")
    release() -- merged by the time the watcher ran, but after this confirmation
    check(paused and #notes==6 and not T.stamps(144,0).ready)
    notes[7]=note(7,owner,"@NikitaTheAlpaca готово")
    release()
    local after=T.stamps(144,0)
    local request=A.latest_directive(after,vitaly)
    check(not paused and not after.waiting and request.id=="i144_8" and A.wakes(vitaly,request,nil,request))
    check(not A.latest_directive(after,nikita) and not A.wakes(agent,request,nil,A.latest_directive(after,agent)))
    release()
    check(#notes==8)
    notes[9]=note(9,bot,"<!-- alpaca-ready: i144_7 -->\n<!-- alpaca -->\n@bayselonarrend, готово.")
    local final=T.stamps(144,0)
    check(not final.waiting and not A.latest_directive(final,vitaly))
    notes[10]=note(10,owner,"@VitalyTheAlpaca продолжай")
    check(A.latest_directive(T.stamps(144,0),vitaly).id=="i144_10")
end
do
    local A=dofile("ci/alpaca/lib/alpaca.lua")
    local agent=A.agent("ksenia")
    local vars={ALPACA_AGENT="ksenia",ALPACA_ISSUE="42"}
    A.env=function(key) return vars[key] or "" end
    local G=dofile(A.lib.."/gitlab.lua")(A)
    local issue,envNotes={},{}
    local function note(id,user,body)
        return {id=id,user=user,author={login=user.username},body=body,
            created_at="2026-12-22T10:00:0"..id.."Z"}
    end
    local ruslan={id=6,username="RuslanTheAlpaca"}
    local header="<!-- alpaca-job: Alpaca/Ruslan/AlpacaReview #123 -->"
    local review=note(1,ruslan,header.."\n<!-- alpaca -->\n\nOK")
    envNotes[1]=review
    envNotes[2]=note(2,ruslan,header.."\n<!-- alpaca -->\r\n\r\n"..A.review_handoff)
    envNotes[3]=note(3,{id=99,username=ruslan.username},"@NikitaTheAlpaca")
    G.notes=function(mr) return mr and {note(2,owner,"Library MR")} or issue end
    G.list=function() error("Unexpected library emoji request") end
    G.comment=function(mr,iid,body,internal)
        check(not mr and iid=="42" and internal)
        local ack=note(4,{id=3,username=agent.login},body)
        ack.internal=true
        table.insert(issue,ack)
        return ack
    end
    local env={open=function(mr)
        check(mr)
        return {{headRefName="alpaca/42",baseRefName="main",number=7},
            {headRefName="alpaca/43",baseRefName="test",number=8}}
    end,notes=function(mr,id) check(mr and id==7);return envNotes end}
    local T=dofile(A.lib.."/targets.lua")(A,env)
    check(#T.tail(43,0)==0)
    local stamps=T.tail(42,7)
    local d=A.latest_directive(stamps,agent)
    check(#stamps==3 and d.id=="e7_2" and not d.nativeIssue and A.wakes(agent,d,nil,d))
    check(A.is_review_handoff(d,review))
    check(not A.is_review_handoff({login=d.login,body=d.body.." Stop"},review))
    check(not A.is_review_handoff({login=d.login,body=d.body:gsub("#123","#124")},review))
    local files={[A.out.."/env-mr.txt"]="7"}
    A.read=function(path) return files[path] end
    A.write=function(path,value) files[path]=value end
    local S=dofile(A.lib.."/stand.lua")(A)
    check(S.choose(d,"7") and S.reviewing())
    T.eyes(d.id)
    T.eyes(d.id)
    d=A.latest_directive(T.stamps(42,7),agent)
    check(#issue==1 and not A.wakes(agent,d,nil,d))
    envNotes[4]=note(5,owner,"@PolinaTheAlpaca проверь")
    local polina=A.agent("polina")
    d=A.latest_directive(T.stamps(42,7),polina)
    check(d.id=="e7_5" and A.wakes(polina,d,nil,d))
    envNotes[5]=note(6,owner,"@NikitaTheAlpaca /admin test")
    check(not M.task(A.latest_directive(T.stamps(42,7),A.agent("nikita")),now))
end
print("Alpaca access checks passed: " .. n)
