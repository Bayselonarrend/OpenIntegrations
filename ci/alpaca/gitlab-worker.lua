-- Called only from a protected GitLab child pipeline. Do not trust issue text as job parameters.
local A=dofile("ci/alpaca/lib/alpaca.lua")
local agent=A.agent(A.env("ALPACA_AGENT"))
local mode=assert(({author="edit",tester="confirm",reviewer="review",analyst="analyze",pipelines="pipelines"})[agent.role])
local check=A.env("OPI_MODE")=="agent-check"
assert(A.env("CI_COMMIT_REF_PROTECTED")=="true" and A.env("CI_COMMIT_BRANCH")=="main")
assert(A.env("CI_PIPELINE_SOURCE")=="parent_pipeline" and A.env("CI_JOB_NAME")=="Alpaca_"..agent.id)
assert(A.env("ALPACA_BRANCH")=="alpaca/"..A.issue())
assert(A.env("CI_ENVIRONMENT_NAME")==(check and "alpaca-watch" or "alpaca-"..agent.id))
local function call(name,...)
    return A.run({"lua","ci/alpaca/"..name..".lua",...})
end
local function run(name,...)
    local code=call(name,...)
    assert(code==0,name.." failed: "..code)
end
A.mkdirs(A.out)
local function session() return dofile("ci/alpaca/lib/ci-session.lua")(A,run,call) end
if A.env("ALPACA_REASON")=="maintenance" then
    assert(not check and A.env("OPI_MODE")=="agent" and agent.id=="nikita")
    assert(A.env("GIT_STRATEGY")=="clone" and A.env("JOB_NAME")=="Alpaca/Nikita/AlpacaAdmin")
    if dofile(A.lib.."/deployment.lua")(A).execute() then return end
    run("prepare-maintenance")
    run("checkout-env")
    session()
    return
end
local CI=dofile(A.lib.."/agent-ci.lua")(A)
local directive
local function ack()
    CI.ack(directive.id)
end
local function idle()
    A.write("verification.txt","none")
end
local state=call("issue-open")
if state==3 and not check then return idle() end
assert(state==0,"Expected open issue")
if not check then
    assert(A.env("OPI_MODE")=="agent")
end
run("checkout")
run("checkout-env")
run("ensure-pr","--lookup")
local mr=A.trim(A.read(A.out.."/pr.txt") or ""):match("^%d+$")
local envMR=A.trim(A.read(A.out.."/env-mr.txt") or ""):match("^%d+$")
local stand=dofile(A.lib.."/stand.lua")(A)
if not check then
    local claim=call("react-eyes")
    if claim==2 then
        local recovered=false
        if (mode=="review" or mode=="analyze") and envMR then
            local stamps=dofile(A.lib.."/targets.lua")(A).stamps(tonumber(A.issue()),tonumber(mr) or 0)
            local view=stand.client().view(true,envMR)
            if stamps.waiting and view.state=="OPEN" and view.isDraft then
                directive={id=stamps.waiting.id,login="NikitaTheAlpaca",
                    body="Проверь [Env !" .. envMR .. "](/main/openintegrations-env/-/merge_requests/" .. envMR .. ").",
                    hops=0,recovery=true}
                A.atomic(A.out.."/directive.json",A.json.encode(directive))
                A.write(A.out.."/attempt.txt","1")
                recovered=true
                dofile(A.lib.."/gitlab.lua")(A).comment(false,A.issue(),
                    "<!-- alpaca-stand-review -->\n<!-- alpaca -->\n\nЧерновик Env MR ещё не прошёл ревью. Продолжаю проверку агентами.",true)
                dofile(A.lib.."/human.lua")(A).label(dofile(A.lib.."/gitlab.lua")(A),A.issue(),false)
            end
        end
        if not recovered then return idle() end
    else
        assert(claim==0,"Cannot claim mention")
        directive=A.decode(A.read(A.out.."/directive.json"),"directive")
    end
    stand.choose(directive,mr)
    envMR=stand.id()
    if mode=="review" and not mr and not envMR then
        dofile(A.lib.."/human.lua")(A).pause(dofile(A.lib.."/gitlab.lua")(A),A.issue(),agent,
            "Для ревью нужен открытый MR. Проверь, что он создан для ветки задачи.")
        idle()
        return ack()
    end
    run("began")
end
run("clear-outputs")
A.write(A.out.."/mode.txt",mode)
run("prepare-task",mode)
assert(#A.read(A.out.."/task.md")>0)
if check then
    run("prepare-mcp","--check")
    print("Prepared "..agent.id.." / "..mode..". Read-only check complete.")
    return
end
local diagnostic=A.read(A.out.."/report-check.json")
diagnostic=diagnostic and A.decode(diagnostic,"diagnostic replay")
session()
local function output(name) return A.trim(A.read(A.out.."/"..name) or "") end
local function changed()
    local code=call("commit-push")
    assert(code==0 or code==2,"Cannot commit agent changes")
    return code==0
end
local function newer(...)
    local code=call("newer-mention",...)
    assert(code==0 or code==2,"Cannot check newer directives")
    return code==0
end
local messages=A.read(A.out.."/messages.json")
messages=messages and A.decode(messages,"queued messages")
local function post(quiet)
    local answer=output("answer.md")
    for _,m in ipairs(messages or {}) do
        if m.target=="issue" and A.trim(m.text)==answer then answer="" end
    end
    if answer~="" and answer~=output("issue-reply.md") then
        if quiet and A.mentions_agent(answer) then run("strip-mentions","quiet","--answer") end
        run("comment-pr",A.out.."/answer.md","issue")
    end
    if messages then
        for i,m in ipairs(messages) do
            A.write(A.out.."/comment.md",m.text)
            if quiet and A.mentions_agent(m.text) then run("strip-mentions","quiet") end
            run("comment-pr",A.out.."/comment.md",m.target,directive.id,tostring(i))
        end
    elseif output("comment.md")~="" then
        if quiet and A.mentions_agent(output("comment.md")) then run("strip-mentions","quiet") end
        run("comment-pr",A.out.."/comment.md","auto")
    end
end
local function handoff(text)
    A.write(A.out.."/comment.md",text)
    run("comment-pr",A.out.."/comment.md","discussion")
end
local function head()
    if stand.reviewing() then return stand.head() end
    local sha,code=A.capture({"git","rev-parse","HEAD"})
    assert(code==0 and #A.trim(sha)==40)
    return A.trim(sha)
end
local function ensure()
    run("ensure-pr")
    mr=assert(output("pr.txt"):match("^%d+$"))
end
if newer() then
    run("restore-tree")
    idle()
    return ack()
end
local wait=output("wait-for-human.txt")
if wait~="" then
    run("restore-tree")
    idle()
    dofile(A.lib.."/human.lua")(A).pause(dofile(A.lib.."/gitlab.lua")(A),A.issue(),agent,wait)
    return ack()
end
local function internal(text)
    dofile(A.lib.."/gitlab.lua")(A).comment(false,A.issue(),A.stamp_job("<!-- alpaca -->\n"..text),true)
end
local function pauseOwner(reason)
    dofile(A.lib.."/human.lua")(A).pause(dofile(A.lib.."/gitlab.lua")(A),A.issue(),agent,reason)
end
local function completedWithoutMR()
    if mr or not messages or not messages[#messages] or messages[#messages].completed~=true then return false end
    dofile(A.lib.."/human.lua")(A).ready(dofile(A.lib.."/gitlab.lua")(A),A.issue(),directive.id,
        "Результат в предыдущем комментарии. MR не создавался.")
    return true
end
if diagnostic then
    local text=output("comment.md")
    local passing=mode=="confirm" and A.mentioned(A.agent("ruslan"),text)
        or output("verdict.txt")=="approve" or output("verdict.txt")=="accept"
    if passing or mode=="confirm" then
        local R=dofile(A.lib.."/report-review.lua")(A)
        local G=dofile(A.lib.."/gitlab.lua")(A)
        assert(mr and diagnostic.sha==head() and G.view(true,mr).headRefOid==diagnostic.sha,"Stale diagnostic replay")
        local verified=passing and R.evidence(diagnostic,text,mode)
        if mode=="confirm" or not verified then
            run("restore-tree")
            idle()
            if verified then
                internal("<!-- alpaca-diagnostics: "..diagnostic.sha.." -->\n"..A.redact(text))
            elseif not passing and A.mentioned(A.agent("nikita"),text) then
                post()
            elseif not diagnostic.passed then
                internal("@NikitaTheAlpaca, версия MR не подтвердила диагностику исходных падений. Проверь повтор и сводку.\n"..diagnostic.details)
            else
                dofile(A.lib.."/human.lua")(A).pause(G,A.issue(),agent,
                    "В заключении нет подтверждения по всем исходным заданиям. Проверь доступность отчётов для повторной проверки.")
            end
            return ack()
        end
    end
end
if mode=="review" or mode=="analyze" then
    local verdict=output("verdict.txt")
    local accept=mode=="analyze" and verdict=="accept"
    local approve=mode=="review" and verdict=="approve"
    assert(accept or approve or verdict=="talk" or verdict=="changes" or verdict=="rework","Missing verdict")
    if accept then
        run("release-files")
        if changed() then
            ensure()
            handoff("@RuslanTheAlpaca проверь обновлённое описание релиза и текущий коммит.")
            return ack()
        end
    else
        run("restore-tree")
    end
    if output("open-pr.txt")=="yes" and not mr then ensure() end
    local reviewing=stand.reviewing()
    local reviewMR=reviewing and envMR or mr
    if (approve or accept) and reviewMR then
        if diagnostic and not reviewing and not CI.diagnosticChecked(mr,head(),mode) then
            internal("@PolinaTheAlpaca, проверь диагностику текущей версии на исходных журналах и передай Руслану.")
            return ack()
        end
        if not reviewing and not CI.checked(mr,head()) then
            handoff("@PolinaTheAlpaca нужна успешная проверка текущей версии перед одобрением.")
            return ack()
        end
        if newer() then return ack() end
        run("approve-pr")
        if accept then
            local ready=call("mark-ready")
            assert(ready==0 or ready==2,"Cannot mark ready")
            if ready==0 then
                local G=reviewing and stand.client() or dofile(A.lib.."/gitlab.lua")(A)
                local view=G.view(true,reviewMR)
                assert(view.state=="OPEN" and not view.isDraft and view.headRefOid==head(),"MR changed after review")
                local label=reviewing and ("[Env !"..reviewMR.."]("..view.url..")") or ("[MR !"..reviewMR.."]("..view.url..")")
                dofile(A.lib.."/human.lua")(A).ready(dofile(A.lib.."/gitlab.lua")(A),A.issue(),directive.id,
                    label.." прошёл проверку агентов. Решение о слиянии за тобой.")
                if reviewing then
                    local target
                    for _,note in ipairs(dofile(A.lib.."/gitlab.lua")(A).notes(false,A.issue())) do
                        local next=note.body:match("<!%-%- alpaca%-env%-next: "..reviewMR.." (%a+) %-%->")
                        if next=="vitaly" or next=="polina" then target=next end
                    end
                    dofile(A.lib.."/human.lua")(A).deploy(dofile(A.lib.."/gitlab.lua")(A),A.issue(),
                        A.agent("nikita"),reviewMR,target)
                end
            elseif not newer("--handoff") then
                pauseOwner("Не удалось подтвердить готовность MR !"..reviewMR..". Проверь актуальность ревью и последние замечания.")
            end
        elseif not newer("--handoff") then
            handoff("@KseniaTheAlpaca, проверь выполнение исходной задачи и готовность MR к проверке владельцем.")
        end
    else
        post()
        if not newer("--handoff") and not completedWithoutMR() then
            pauseOwner("Обсуждение завершилось без подтверждения готовности. Посмотри последнее заключение и уточни следующий шаг.")
        end
    end
    return ack()
end
if mode=="pipelines" then run("ci-files")
elseif mode=="confirm" then run("polina-files")
else run("drop-author-tests") end
local dirty=call("git-dirty")
assert(dirty==0 or dirty==2,"Cannot inspect changes")
if mode~="pipelines" and dirty==0 then
    local function dictionary() return A.run({"oscript","./ci/os/internal/Classes/DictionariesMethods.os"}) end
    local code=dictionary()
    if code==111 then
        A.write(A.out.."/mode.txt","translate-dict")
        run("prepare-task","translate-dict")
        session()
        A.write(A.out.."/mode.txt",mode)
        code=dictionary()
    end
    assert(code==0,"Dictionary validation failed")
    if mode=="edit" then run("drop-author-tests") else run("polina-files") end
end
local committed=changed()
local envMR=mode=="pipelines" and output("env-mr.txt"):match("^%d+$")
local openLibrary=output("open-pr.txt")=="yes" and not envMR
if openLibrary and not committed then
    local paths,status=A.capture({"git","diff","--name-only","--no-renames","-z","origin/main...HEAD"})
    assert(status==0,"Cannot inspect task branch")
    openLibrary=dofile(A.lib.."/changes.lua")(A).substantive(paths)
end
if committed or openLibrary then ensure() end
local function finishDiscussion()
    post()
    -- Check trusted notes in GitLab, including the MR, after publishing the queue.
    if newer("--handoff") or completedWithoutMR() then return end
    if output("failure-triage.txt")~="yes" then
        return pauseOwner("Нет подтверждения готовности задачи. Проверь последний ответ и уточни дальнейшее действие.")
    end
    if mode=="confirm" and not directive.nikitaSeen and directive.login~="NikitaTheAlpaca"
        and (directive.hops or 0)<15 then
        A.write(A.out.."/comment.md","Оркестратор передаёт диагностику автоматически.\n\n@NikitaTheAlpaca, проверь недостающие данные по падению из этой задачи. Сверь журналы и состояние стенда. Передай результат исполнителю, а если продолжить нельзя, запроси решение владельца через wait_for_human.")
        run("comment-pr",A.out.."/comment.md","internal")
        if newer("--handoff") then return end
    end
    pauseOwner("Разбор завершён без дальнейшего поручения. Посмотри последний отчёт и уточни следующий шаг или закрой задачу, если результат подтверждён.")
end
if mode=="pipelines" then
    if envMR then
        -- Capture the intended tester before suppressing all live mentions.
        local target
        for _,m in ipairs(messages or {{text=output("comment.md")}}) do
            for _,id in ipairs({"vitaly","polina"}) do
                if A.mentioned(A.agent(id),m.text) then target=id;break end
            end
            if target then break end
        end
        if not target and output("failure-triage.txt")=="yes" then target="polina" end
        A.write(A.out.."/env-link.md","Изменения стенда отправлены в [Env !"..envMR.."](/main/openintegrations-env/-/merge_requests/"..envMR..")."
            ..(target and ("\n<!-- alpaca-env-next: "..envMR.." "..target.." -->") or ""))
        run("comment-pr",A.out.."/env-link.md","internal",directive.id,"0")
        post(true)
        A.write(A.out.."/comment.md","Черновик [Env !"..envMR.."](/main/openintegrations-env/-/merge_requests/"..envMR..") открыт. Проверь изменения стенда.")
        run("mention-reviewer")
        run("comment-pr",A.out.."/comment.md","internal")
        return ack()
    end
    if committed and not newer() then
        if output("failure-triage.txt")=="yes" and dofile(A.lib.."/report-review.lua")(A).required(
            assert(dofile(A.lib.."/changes.lua")(A).read())) then
            post(true)
            internal("@PolinaTheAlpaca, независимо проверь диагностику текущего MR на исходных журналах. Передай Руслану только после проверки всех заданий.")
            return ack()
        end
        A.write(A.out.."/started.txt","gitlab")
        if messages then
            if not A.mentions_agent(output("comment.md")) then
                A.write(A.out.."/comment.md","Черновик MR открыт. Проверь изменения CI.")
                run("mention-reviewer")
                table.insert(messages,{text=output("comment.md"),target="discussion"})
            end
        elseif output("issue-reply.md")~="" then
            run("comment-pr",A.out.."/issue-reply.md","issue")
            A.write(A.out.."/comment.md","Черновик MR открыт. Проверь изменения CI.")
        end
        if not messages then run("mention-reviewer") end
    end
    finishDiscussion()
    return ack()
end
local request=CI.request(mode,committed,output("comment.md"))
A.write("verification.txt",request)
if request=="none" then
    finishDiscussion()
    return ack()
end
if mode=="edit" then
    local stale=call("rebuild-changed","--check")
    assert(stale==0 or stale==3,"Cannot inspect add-ins")
    if stale==0 then
        run("rebuild-changed")
        assert(A.run({"lua","src/addins/publish-addins.lua","addins-alpaca-"..A.issue()})==0,"Add-in publication failed")
        run("overlay")
    end
end
if not mr then
    -- Explicit test-only requests also need an isolated target for generated data.
    assert(A.run({"git","push","origin","HEAD:"..A.branch()})==0)
end
post(true)
A.write("claim.json",A.json.encode({id=directive.id,attempt=tonumber(output("attempt.txt")),head=head(),
    issue=A.issue(),mr=mr,agent=agent.id,began=output("began.txt"),source=dofile(A.lib.."/verification.lua")(A).source()}))
