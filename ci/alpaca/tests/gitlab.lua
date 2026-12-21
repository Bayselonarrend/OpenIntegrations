-- GitLab worker decision and completion regression cases. No network or checkout.
local A=dofile("ci/alpaca/lib/alpaca.lua")
A.agents()
local files={}
local env={CI_PIPELINE_ID="30",CI_JOB_NAME="Finish_polina",CI_COMMIT_BRANCH="main",
    CI_COMMIT_REF_PROTECTED="true",CI_PIPELINE_SOURCE="pipeline",ALPACA_AGENT="polina",ALPACA_ISSUE="65",CI_ENVIRONMENT_NAME="alpaca-polina"}
A.env=function(k) return env[k] or "" end
A.read=function(path) return files[path] end
A.capture=function() return "",1 end
local CI=dofile(A.lib.."/agent-ci.lua")(A)
local function put(k,v) files[A.out.."/"..k..".txt"]=v end
assert(CI.request("confirm",false,"")=="none")
put("test-job","OPITest/OpiSplitTests/Tar/OpiOsWinRu")
assert(CI.request("confirm",false,"")=="os Tar")
put("yaxunit","server")
assert(CI.request("confirm",false,"")=="1c Tar")
put("test-job",nil)
assert(CI.request("edit",true,"")=="1c all")
put("yaxunit",nil)
assert(CI.request("confirm",false,"@RuslanTheAlpaca")=="os all")
put("test-job","bad")
assert(not pcall(CI.request,"confirm",false,""))
assert(A.nikita_path(".gitlab-ci.yml"))
local sha=string.rep("a",40)
local claim={id="i65_17",issue="65",mr="7",agent="polina",attempt=1,head=sha,began="2026"}
local status,head,posted,ack="success",sha
local G=dofile(A.lib.."/gitlab.lua")(A)
G.notes=function() return {} end
G.view=function() return {headRefOid=head} end
G.list=function(path)
    if path=="/pipelines/30/bridges" then return {{name="Build_polina",downstream_pipeline={id=31},status=status}} end
    if path:match("/diff$") then return {} end
    assert(path=="/pipelines/31/jobs")
    return {{id=42,name="Commit",status=status}}
end
local paused=false
G.api=function(path,method,data)
    if path=="/issues/65" and method=="PUT" then paused=data.add_labels=="waiting-for-human";return end
    if method=="POST" then assert(path=="/issues/65/notes/17/award_emoji");ack=true;return end
    if path=="/pipelines/31" then return {status=status} end
    if path:match("/repository/commits/") then return {parent_ids={}} end
    assert(path=="/jobs/42/artifacts/generated.env")
    return "OPI_REVISION="..sha.."\n"
end
G.comment=function(mr,id,text,internal)
    assert(mr and id=="7" or internal and id=="65")
    posted=text
    return {internal=internal,body=text}
end
local function finish()
    posted,ack=nil,false
    files["claim.json"]=A.json.encode(claim)
    files["verification.txt"]="os Tar"
    local script=assert(loadfile("ci/alpaca/gitlab-finish.lua"))
    setfenv(script,setmetatable({dofile=function(path)
        if path:match("/alpaca.lua$") then return A end
        return dofile(path)
    end},{__index=_G}))
    script()
end
finish()
assert(ack and posted:find("@RuslanTheAlpaca") and posted:find(sha))
claim.mr=nil
finish()
assert(ack and posted:find("alpaca%-ready") and posted:find("@bayselonarrend") and not paused)
local outcome=posted
G.notes=function() return {{internal=true,body=outcome,author={login="PolinaTheAlpaca"}}} end
finish()
assert(ack and not posted)
G.notes=function() return {} end
claim.mr="7"
head=string.rep("b",40)
finish()
assert(ack and paused and posted:find("@bayselonarrend") and not posted:find("@RuslanTheAlpaca"))
paused=false
status="failed"
finish()
assert(not ack and posted:find("alpaca%-retry"))
claim.attempt=3
finish()
assert(ack and paused and posted:find("@bayselonarrend"))
local waiting={{nativeIssue=true,internal=true,login="PolinaTheAlpaca",body=posted,id="i65_10",at="1"},
    {login="bayselonarrend",ownerId=1,unedited=true,at="2",body="@PolinaTheAlpaca готово"}}
dofile(A.lib.."/human.lua")(A).annotate(waiting)
assert(waiting.waiting==waiting[1] and waiting.ready==waiting[2])
env.CI_PROJECT_PATH="main/openintegrations"
-- Pipeline 967 returned the cleanup failure first. Escalate the root cause
-- privately, even when the original verification discussion is in an MR.
do
    local list,api,comment,notes=G.list,G.api,G.comment,G.notes
    local rows={}
    local jobs={{id=2432,name="SaveTestData",status="failed"},{id=2307,name="Prepare",status="failed"}}
    local trace
    G.list=function(path)
        if path=="/pipelines/31/jobs" then return jobs end
        if path:find("/award_emoji",1,true) then return {} end
        return list(path)
    end
    G.api=function(path,...)
        if path=="/jobs/77/trace" then return trace end
        if path=="/jobs/2307/trace" then return "secret big-floppa.lua:14: Invalid mode" end
        if path=="/jobs/2432/trace" then return "Test workspace belongs to another pipeline" end
        return api(path,...)
    end
    G.notes=function(mr)return mr and {} or rows end
    G.comment=function(mr,id,text,internal)
        assert(not mr and id=="65" and internal)
        posted=text
        return {internal=true,body=text}
    end
    claim.attempt=1
    finish()
    assert(ack and posted:find("@NikitaTheAlpaca") and posted:find("Invalid mode",1,true))
    assert(posted:find("/-/jobs/2307",1,true) and not posted:find("secret") and not posted:find("alpaca%-retry"))
    rows[1]={id=90,internal=true,created_at="2026-12-22T10:00:00Z",body=posted,
        author={login="PolinaTheAlpaca"},user={id=5,username="PolinaTheAlpaca"}}
    finish()
    assert(ack and not posted)
    rows[1].body=rows[1].body:gsub("i65_17","i65_12")
    claim.began="2026-12-22T10:01:00Z"
    finish()
    assert(ack and posted:find("@bayselonarrend") and not posted:find("@NikitaTheAlpaca"))
    rows={}
    jobs={{id=77,name="os_ru_S3",status="failed",failure_reason="runner_system_failure"}}
    finish()
    assert(ack and posted:find("@NikitaTheAlpaca") and posted:find("Runner"))
    jobs[1].failure_reason="script_failure"
    trace="2026-12-21T16:28:24.109905Z 01O Сообщение: Не удалось получить файл! {Сервер вернул статус 502: secret}\r\n"
    finish()
    assert(ack and posted:find("@NikitaTheAlpaca") and posted:find("os_ru_S3") and posted:find("HTTP 502"))
    assert(posted:find("/-/jobs/77",1,true) and not posted:find("secret") and not posted:find("alpaca%-retry"))
    jobs[1].name="os_en_S3"
    trace="Message: The server returned the status 503: secret"
    finish()
    assert(ack and posted:find("HTTP 503"))
    jobs[1].name="server_ru_HTTP"
    trace="Сообщение: HTTP/1.1 504 Gateway Timeout"
    finish()
    assert(ack and posted:find("HTTP 504"))
    trace="HTTP 502 Bad Gateway\nСообщение: HTTP 401, код 5020\nMessage: HTTP 5020"
    G.comment=comment
    finish()
    assert(not ack and posted:find("alpaca%-retry") and not posted:find("@NikitaTheAlpaca"))
    G.list,G.api,G.notes=list,api,notes
end
env.CI_JOB_ID="2056"
local agent={id="polina",login="PolinaTheAlpaca"}
local marker="<!-- alpaca-attempt: i130_659 -->"
local attempts=dofile(A.lib.."/attempts.lua")(A,G)
G.api=function(path,method,data,optional,raw)
    assert(method=="GET" and not data and optional)
    if path=="/jobs/2069" then error("secret API response") end
    if path=="/jobs/2056" then return {name="Alpaca_polina",status="canceled"} end
    if path=="/jobs/2043" then return {name="Alpaca_polina",status="failed"} end
    assert(raw and path=="/jobs/2043/trace")
    return "curl: (28) secret\nEmpty download: https://example.org/mcp-bsl-context-0.3.2.jar\nprepare-mcp failed: 1"
end
local history={{body=marker.."\nPolinaTheAlpaca · GitLab job #2043 · попытка 1"}}
local retry,stop=attempts.message(agent,marker,history,false)
assert(not stop and retry:find("[GitLab job #2056](/main/openintegrations/-/jobs/2056)",1,true))
assert(retry:find("попытка 2 из 3",1,true) and retry:find("BSL MCP",1,true))
history[2]={body=retry}
env.CI_JOB_ID="2069"
history[3]={body=attempts.message(agent,marker,history,false)}
local final,done=attempts.message(agent,marker,history,false)
assert(done and final:find("BSL MCP") and final:find("отменено") and final:find("диагностику"))
assert(not final:find("secret") and not final:find("example.org") and not final:find(marker,1,true))
for _,id in ipairs({2043,2056,2069}) do assert(final:find("/-/jobs/"..id..")",1,true)) end
local limit,blocked=attempts.message(agent,marker,{},true)
assert(blocked and limit:find("16 запусков"))
-- Replay a failed claim through the worker's actual dispatch path.
local nikita=A.agent("nikita")
local function internal(id,who,body)
    return {id="i130_"..id,login=who,internal=true,nativeIssue=true,body=body,at=tostring(id),eyes={}}
end
local rows={internal(659,"KseniaTheAlpaca","@PolinaTheAlpaca разбери S3"),
    internal(663,agent.login,history[1].body),internal(664,agent.login,retry)}
local trace=G.api
G.api=function(path,...)
    if path=="/jobs/2056" then return {name="Alpaca_polina",status="failed",pipeline={id=123}} end
    if path=="/jobs/2056/trace" then return trace("/jobs/2043/trace",...) end
    return trace(path,...)
end
env.ALPACA_ISSUE="130"
env.GITLAB_CI="true"
local calls,acks=0,0
local function replay()
    local script=assert(loadfile("ci/alpaca/react-eyes.lua"))
    G.comment=function(mr,id,body,private)
        assert(not mr and tostring(id)=="130" and private)
        calls=calls+1
        rows[#rows+1]=internal(665,agent.login,body)
    end
    setfenv(script,setmetatable({arg={[0]="ci/alpaca/react-eyes.lua"},
        os={exit=function(code)error(code,0)end},dofile=function(path)
            if path:match("/alpaca.lua$") then return A end
            if path:match("/targets.lua$") then return function()
                return {stamps=function()return rows end,eyes=function(id)
                    assert(id=="i130_659")
                    acks=acks+1
                end}
            end end
            return dofile(path)
        end},{__index=_G}))
    local ok,code=pcall(script)
    assert(not ok and code==2,tostring(code))
end
replay()
local escalation=rows[4]
assert(calls==1 and acks==1 and escalation.body:find("pipeline #123",1,true))
assert(escalation.body:find("@NikitaTheAlpaca",1,true) and not escalation.body:find("secret"))
assert(A.wakes(nikita,escalation,nil,A.latest_directive(rows,nikita)))
replay()
assert(calls==1 and acks==2)
local _,sent=attempts.history(rows,agent,"i130_700")
assert(sent)
local pair={history[1],history[2]}
local function ownerOnly(who,hops,prior)
    local body,stop=attempts.message(who,marker,pair,hops,prior)
    assert(stop and body:find("@bayselonarrend") and not body:find("@NikitaTheAlpaca"))
end
ownerOnly(agent,false,sent)
ownerOnly(agent,true,false)
rows[#rows+1]=internal(701,"bayselonarrend","@PolinaTheAlpaca повтори")
local _,reset=attempts.history(rows,agent,"i130_701")
assert(not reset)
G.api=function()return {name="Alpaca_nikita",status="failed",failure_reason="runner_system_failure"}end
ownerOnly(nikita,false,false)
G.api=function(path)
    if path:find("/trace") then return "Missing required MCP decision" end
    return {name="Alpaca_polina",status="failed"}
end
local normal,halt=attempts.message(agent,marker,pair,false,false)
assert(not halt and normal:find("попытка 3 из 3",1,true))
G.api=function(path)
    if path:find("/trace") then return "Issue branch has independent edits to ci/alpaca/tests/diagnostics.lua" end
    return {name="Alpaca_nikita",status="failed"}
end
local conflict,blocked=attempts.message(nikita,marker,pair,false,false)
assert(blocked and conflict:find("ci/alpaca/tests/diagnostics.lua",1,true))
-- #130: a new attempt can hand off even when slot 1 was used by a prior attempt.
local sentNotes={}
G.notes=function()return sentNotes end
G.comment=function(mr,id,text,internal)
    assert(internal and not mr)
    sentNotes[#sentNotes+1]={body=text,author={login=agent.login}}
end
local publish=assert(loadfile("ci/alpaca/comment-pr.lua"))
setfenv(publish,setmetatable({arg={[0]="ci/alpaca/comment-pr.lua","body","internal","i130_740","1"},
    dofile=function(path)
        if path:match("/alpaca.lua$") then return A end
        return dofile(path)
    end},{__index=_G}))
put("attempt","1")
files.body="Summary"
publish()
put("attempt","3")
files.body="@NikitaTheAlpaca check S3"
publish()
publish()
assert(#sentNotes==2 and sentNotes[2].body:find("@NikitaTheAlpaca"))
do
    local polina={author={login="PolinaTheAlpaca"},internal=true,body="<!-- alpaca-diagnostics: "..sha.." -->"}
    local ruslan={author={login="RuslanTheAlpaca"},body="<!-- alpaca-approval: "..sha.." -->"}
    local reviews={}
    G.notes=function(mr)return mr and reviews or {polina} end
    assert(CI.diagnosticChecked(2,sha,"review"))
    assert(not CI.diagnosticChecked(2,string.rep("c",40),"review"))
    assert(not CI.diagnosticChecked(2,sha,"analyze"))
    reviews[1]=ruslan
    assert(CI.diagnosticChecked(2,sha,"analyze"))
    polina.internal=false
    assert(not CI.diagnosticChecked(2,sha,"analyze"))
end
print("GitLab verification, retry, stale SHA and handoff checks passed")
