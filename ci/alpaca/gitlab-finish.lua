-- Runs on the protected checkout even when compilation or tests failed.
local A=dofile("ci/alpaca/lib/alpaca.lua")
local G=dofile(A.lib.."/gitlab.lua")(A)
local CI=dofile(A.lib.."/agent-ci.lua")(A)
local agent=A.env("ALPACA_AGENT")
local pipeline=A.env("CI_PIPELINE_ID")
assert(A.env("CI_COMMIT_BRANCH")=="main" and A.env("CI_COMMIT_REF_PROTECTED")=="true")
assert((agent=="vitaly" or agent=="polina") and A.env("CI_ENVIRONMENT_NAME")=="alpaca-"..agent)
assert(A.env("CI_JOB_NAME")=="Finish_"..agent and pipeline:match("^%d+$"))
assert(A.env("CI_PIPELINE_SOURCE")=="pipeline")
local request=A.trim(A.read("verification.txt") or "")
if request=="" or request=="none" then return end
local claim=A.decode(assert(A.read("claim.json")),"claim")
assert(claim.issue==A.issue() and claim.agent==agent and claim.id:match("^[ime]%d+_%d+$"))
local mr=claim.mr
local id=mr or claim.issue
local marker="<!-- alpaca-result: "..pipeline.." -->"
local function post(body)
    G.comment(mr~=nil,id,A.stamp_job("<!-- alpaca -->\n"..marker.."\n"..body),not mr)
end
for _,note in ipairs(G.notes(mr~=nil,id)) do
    if note.author.login==A.agent(agent).login and note.body:find(marker,1,true) then
        if note.body:find("<!-- alpaca-retry -->",1,true) then return end
        return CI.ack(claim.id)
    end
end
local bridge
for _,job in ipairs(G.list("/pipelines/"..pipeline.."/bridges")) do
    if job.name=="Build_"..agent then bridge=job end
end
local child=bridge and type(bridge.downstream_pipeline)=="table" and bridge.downstream_pipeline.id
local status=child and G.api("/pipelines/"..child).status or "missing"
local jobs=child and G.list("/pipelines/"..child.."/jobs") or {}
local failures,commit={},nil
for _,job in ipairs(jobs) do
    if job.name=="Commit" then commit=job.id end
    if job.status=="failed" or job.status=="canceled" then
        failures[#failures+1]=job.name.." (#"..job.id..")"
    end
end
local label="GitLab pipeline #"..(child or pipeline).." · "..request
local T=dofile(A.lib.."/targets.lua")(A)
local stamps=T.stamps(tonumber(claim.issue),tonumber(mr))
local attempts=dofile(A.lib.."/attempts.lua")(A,G)
local _,escalated,stopped=attempts.history(stamps,A.agent(agent),claim.id)
if stopped then return CI.ack(claim.id) end
for _,row in ipairs(stamps) do
    if row.id~=claim.id and A.timekey(row.at)>claim.began and A.mentions_agent(row.body) then
        post(label..". Получено новое указание, передача остановлена.")
        return CI.ack(claim.id)
    end
end
if status~="success" or bridge.status~="success" or #failures>0 then
    local infrastructure=status=="failed" and attempts.verification(jobs)
    if infrastructure then
        local send=not escalated and A.hops(stamps)<15 and not stamps.waiting
        local target=send and "nikita" or "owner"
        local action=send and "@NikitaTheAlpaca, проверь инфраструктуру сборки и тестовый стенд. После устранения причины один раз вызови меня для повторной проверки исходной задачи."
            or "@bayselonarrend, автоматическая передача остановлена. Проверь сбой CI."
        local body="<!-- alpaca-stop: "..claim.id.." "..target.." -->\n"
            ..A.stamp_job("<!-- alpaca -->\n"..marker.."\n"..label.." · "..infrastructure.."\n\n"..action)
        dofile(A.lib.."/human.lua")(A).stop(G,claim.issue,A.agent(agent),body)
        return CI.ack(claim.id)
    end
    local retry=claim.attempt<attempts.limit and status~="canceled"
    local details=#failures>0 and table.concat(failures,", ",1,math.min(#failures,12)) or status
    local report=label..". Проверка не пройдена. "..details
    if retry then return post(report.."\nПовторю разбор исходной задачи при следующем опросе.\n<!-- alpaca-retry -->") end
    dofile(A.lib.."/human.lua")(A).stop(G,claim.issue,A.agent(agent),
        "<!-- alpaca-stop: "..claim.id.." owner -->\n"..A.stamp_job("<!-- alpaca -->\n"..marker.."\n"..report..
        "\n@bayselonarrend, автоматическая обработка остановлена."))
    return CI.ack(claim.id)
end
assert(commit,"Missing generation job")
local artifact=G.api("/jobs/"..commit.."/artifacts/generated.env","GET",nil,false,true)
local sha=assert(artifact:match("^OPI_REVISION=(%x+)%s*$"))
assert(#sha==40)
local head=mr and G.view(true,mr).headRefOid or sha
local function parentOf(rev,parent,title)
    local c=G.api("/repository/commits/"..rev)
    return #c.parent_ids==1 and c.parent_ids[1]==parent and c.title==title
end
local current=sha==claim.head or parentOf(sha,claim.head,"Main build (GitLab CI)")
if head~=sha then
    current=current and parentOf(head,sha,"Test data update (GitLab CI "..child..")")
    local diff=G.list("/repository/commits/"..head.."/diff")
    current=current and #diff==1 and diff[1].new_path=="data.sqlite.gpg" and diff[1].old_path=="data.sqlite.gpg"
end
if not current then
    dofile(A.lib.."/human.lua")(A).stop(G,claim.issue,A.agent(agent),
        "<!-- alpaca-stop: "..claim.id.." owner -->\n"..A.stamp_job("<!-- alpaca -->\n"..marker..
        "\n@bayselonarrend, "..label..". Ветка изменилась после начала проверки. Уточни, какую версию проверить."))
    return CI.ack(claim.id)
end
local text=label..". Проверки прошли, RU и EN. Коммит "..head.."."
if mr and agent=="vitaly" then
    local handoff={source=claim.source,issue=tonumber(claim.issue),build=tonumber(A.env("BUILD_NUMBER")),
        light=true,platform=request:match("^1c") and "server" or "none",outcome="pass",tests=request}
    text=text.."\n@PolinaTheAlpaca проверь покрытие и заверши полную сборку перед ревью.\n<!-- alpaca-handoff: "..A.json.encode(handoff).." -->"
elseif mr then
    text=text.."\n@RuslanTheAlpaca проверь изменения.\n<!-- alpaca-verified: "..head.." "..child.." -->"
end
if mr then
    post(text)
else
    dofile(A.lib.."/human.lua")(A).ready(G,claim.issue,claim.id,marker.."\n"..text)
end
CI.ack(claim.id)
