-- Exercise the actual GitLab entry point. All Git, T3 and network operations are in memory.
local real=dofile
local base=real("ci/alpaca/lib/alpaca.lua")
local function worker(id,decision,opt)
    opt=opt or {}
    local env={ALPACA_AGENT=id,ALPACA_ISSUE="65",ALPACA_BRANCH="alpaca/65",
        CI_ENVIRONMENT_NAME="alpaca-"..id,CI_COMMIT_REF_PROTECTED="true",CI_COMMIT_BRANCH="main",
        CI_PIPELINE_SOURCE="parent_pipeline",CI_JOB_NAME="Alpaca_"..id,OPI_MODE="agent"}
    local calls,files={},{}
    local function write(k,v) files[k]=v end
    local function out(k,v) write(base.out.."/"..k,v) end
    local function event(key) calls[#calls+1]=key end
    local translations=0
    local delivered=false
    local a
    local function command(args)
        if args[1]=="oscript" then
            translations=translations+1
            if opt.translate and translations==1 then return 111 end
            return 0
        end
        local name=assert(args[2]:match("([^/]+)%.lua$"))
        event(name)
        if name=="mark-ready" and opt.blocked then return 2 end
        if name=="strip-mentions" then
            local strip=assert(loadfile(args[2]))
            setfenv(strip,setmetatable({arg={[0]=args[2],args[3],args[4]},dofile=function()return a end,
                os={exit=function(code)assert(code==0)end}},{__index=_G}))
            strip()
        end
        if name=="comment-pr" and opt.deferred then assert(not base.mentions_agent(files[args[3]])) end
        if name=="comment-pr" and not opt.lost and base.mentions_agent(files[args[3]]) then delivered=true end
        if name=="ensure-pr" then out("pr.txt",args[3] and opt.pending and "pending" or "7") end
        if name=="react-eyes" then out("directive.json",base.json.encode({id="i65_10",nikitaSeen=opt.seen}));out("attempt.txt","1") end
        if name=="comment-pr" and args[5] then
            assert(args[5]=="i65_10")
            event(args[4]..args[6].." "..files[args[3]])
        elseif name=="comment-pr" and args[4]=="internal" and files[args[3]]:find("@NikitaTheAlpaca",1,true) then
            event("diagnose")
        end
        if name=="newer-mention" then return (opt.newer or args[3]=="--handoff" and delivered) and 0 or 2 end
        if name=="commit-push" or name=="git-dirty" then return opt.edited and 0 or 2 end
        if name=="prepare-task" then
            out("task.md","task")
            if opt.diagnostic then
                out("report-check.json",base.json.encode({sha=string.rep("a",40),passed=not opt.failed,details="#19 state=INVALID"}))
                if not opt.unread then out("reviewed-job-19",string.rep("a",40)) end
            end
        end
        if name=="rebuild-changed" and args[3] and not opt.addin then return 3 end
        return 0
    end
    a={agent=base.agent,agents=base.agents,reacts=base.reacts,mentioned=base.mentioned,stamp_job=base.trim,redact=base.trim,
        review_handoff=base.review_handoff,
        is_notes=base.is_notes,is_feelings=base.is_feelings,
        mentions_agent=base.mentions_agent,issue=function()return "65" end,trim=base.trim,decode=base.decode,
        json=base.json,out=base.out,lib=base.lib,mkdirs=function()end,run=command,
        env=function(k)return env[k] or "" end,write=write,read=function(k)return files[k] end,
        isfile=function(k)return files[k]~=nil end,
        capture=function(args)
            if args[2]=="diff" then return opt.paths or "ci/lua/plan.lua\0",0 end
            if args[2]=="rev-parse" then return string.rep("a",40),0 end
            return "",1
        end}
    local function mock(p)
        if p:match("/gitlab.lua$") then return function()
            return {
                view=function()return {headRefOid=string.rep("a",40),state="OPEN",url="/merge_requests/7"}end,
                notes=function()return {} end,
                path=function(mr,iid) assert(not mr and iid=="65");return "/issues/65" end,
                comment=function(mr,iid,body,internal)
                    if body:find("alpaca-ready:",1,true) then
                        assert(not mr and iid=="65" and internal and body:find("@bayselonarrend",1,true))
                        if opt.pending then assert(not body:find("MR !",1,true))
                        else assert(body:find("[MR !7](/merge_requests/7)",1,true)) end
                        event("owner-ready")
                        return {internal=true,body=body}
                    end
                    if opt.diagnostic and not body:find("alpaca-waiting-for-human",1,true) then
                        assert(not mr and internal)
                        event(body)
                        return
                    end
                    assert(not mr and iid=="65" and internal and body:find("alpaca-waiting-for-human",1,true))
                    if opt.deferred then assert(body:find("alpaca-env: 17 "..opt.deferred,1,true)) end
                    event("private")
                    return {internal=true,body=body}
                end,
                api=function(path,method,data)
                    if path=="/issues/65" and method=="PUT" and data.add_labels=="waiting-for-human" then event("label") end
                end,
            }
        end end
        if p:match("/alpaca.lua$") then return a end
        if p:match("/agent%-ci.lua$") then return function()
            local ci=real(p)(a)
            ci.ack=function(note)assert(note=="i65_10");event("ack")end
            ci.checked=function()return not opt.stale end
            ci.diagnosticChecked=function()return not opt.missing end
            return ci
        end end
        if p:match("/ci%-session.lua$") then return function()
            local mode=files[a.out.."/mode.txt"]
            event(mode)
            if opt.crash then error("Mock interruption") end
            if mode~="translate-dict" then
                for key,value in pairs(decision) do out(key,value) end
            end
        end end
        return real(p)
    end
    local script=assert(loadfile("ci/alpaca/gitlab-worker.lua"))
    setfenv(script,setmetatable({dofile=mock},{__index=_G}))
    local ok,err=pcall(script)
    if opt.crash then assert(not ok and tostring(err):find("Mock interruption")) else assert(ok,err) end
    return table.concat(calls," "),files["verification.txt"]
end
local accept={["verdict.txt"]="accept",["comment.md"]="ok"}
local standalone={["verdict.txt"]="talk",["messages.json"]=base.json.encode({{target="issue",text="Done",completed=true}})}
assert(worker("ksenia",standalone,{pending=true}):find("owner%-ready ack$"))
assert(worker("ksenia",standalone):find("private label ack$"))
local verified={["comment.md"]="#19 INVALID @RuslanTheAlpaca"}
assert(worker("polina",verified,{diagnostic=true}):find("alpaca%-diagnostics:"))
assert(worker("polina",verified,{diagnostic=true,failed=true}):find("@NikitaTheAlpaca"))
assert(worker("polina",verified,{diagnostic=true,unread=true}):find("private label ack$"))
local review={["comment.md"]="#19 INVALID",["verdict.txt"]="approve"}
assert(worker("ruslan",review,{diagnostic=true,missing=true}):find("@PolinaTheAlpaca"))
assert(worker("ruslan",review,{diagnostic=true}):find("approve%-pr"))
review["verdict.txt"]="accept"
assert(not worker("ksenia",review,{diagnostic=true}):find("approve%-pr"))
review["comment.md"]="Исходная цель #19 INVALID. Осталось проверить тест."
assert(worker("ksenia",review,{diagnostic=true}):find("approve%-pr"))
local pair={{target="internal",text="@VitalyTheAlpaca fix"},{target="internal",text="Summary"}}
local multi=worker("nikita",{["failure-triage.txt"]="yes",["messages.json"]=base.json.encode(pair),
    ["comment.md"]=pair[1].text.."\n\n"..pair[2].text})
assert(multi:find("internal1 @VitalyTheAlpaca fix comment-pr internal2 Summary newer-mention ack",1,true))
assert(not multi:find("private label"))
local triage={["failure-triage.txt"]="yes",["comment.md"]="missing diagnostics"}
assert(worker("polina",triage):find("diagnose newer%-mention ack$"))
assert(worker("polina",triage,{seen=true}):find("private label ack$"))
assert(worker("nikita",triage):find("private label ack$"))
assert(not worker("polina",{["comment.md"]="answer"}):find("diagnose"))
triage["comment.md"]="@VitalyTheAlpaca fix"
assert(worker("polina",triage):find("comment%-pr newer%-mention ack$"))
assert(worker("vitaly",triage,{lost=true}):find("private label ack$"))
triage["test-job.txt"]="OPITest/OpiSplitTests/Tar/OpiOsWinRu"
assert(not worker("polina",triage):find("diagnose"))
for _,id in ipairs({"polina","vitaly","nikita","ruslan","ksenia"}) do
    local events,request=worker(id,{["wait-for-human.txt"]="QR"},{edited=true})
    assert(request=="none" and events:find("restore%-tree private label ack$") and not events:find("commit%-push"))
end
local approve={["verdict.txt"]="approve",["comment.md"]="ok"}
assert(worker("ksenia",accept):find("approve%-pr mark%-ready owner%-ready ack$"))
assert(worker("ksenia",accept,{blocked=true}):find("private label ack$"))
assert(not worker("ksenia",accept,{edited=true}):find("approve%-pr"))
assert(worker("ruslan",approve):find("approve%-pr newer%-mention comment%-pr ack"))
assert(worker("ruslan",{["verdict.txt"]="changes",["comment.md"]="No assignee"}):find("private label ack$"))
assert(not worker("ruslan",approve,{newer=true}):find("approve%-pr"))
assert(not worker("ruslan",approve,{stale=true}):find("approve%-pr"))
assert(not worker("ruslan",approve,{crash=true}):find("ack"))
assert(worker("nikita",{["open-pr.txt"]="yes"},{pending=true}):find("commit%-push ensure%-pr"))
local notes=".agents/notes/nikita/test.md\0ci/alpaca/agents/nikita/feelings.txt\0"
assert(not worker("nikita",{["open-pr.txt"]="yes"},{paths=notes}):find("commit%-push ensure%-pr"))
local envOnly=worker("nikita",{["env-mr.txt"]="17",["open-pr.txt"]="yes"})
assert(envOnly:find("openintegrations-env/-/merge_requests/17",1,true) and not envOnly:find("commit%-push ensure%-pr"))
assert(envOnly:find("mention%-reviewer") and envOnly:find("comment%-pr ack$") and not envOnly:find("private label"))
local deferred=worker("nikita",{["env-mr.txt"]="17",["messages.json"]=base.json.encode(pair),
    ["answer.md"]="@VitalyTheAlpaca after deployment"},{deferred="vitaly"})
assert(deferred:find("internal1 VitalyTheAlpaca fix",1,true) and deferred:find("mention%-reviewer"))
assert(not deferred:find("private label"))
assert(worker("nikita",{["env-mr.txt"]="17",["failure-triage.txt"]="yes"},
    {deferred="polina"}):find("mention%-reviewer") and not worker("nikita",{["env-mr.txt"]="17",["failure-triage.txt"]="yes"},
    {deferred="polina"}):find("private label"))
local C=real(base.lib.."/changes.lua")(base)
assert(not C.substantive(notes) and C.substantive(notes.."ci/alpaca/lib/gitlab-reports.lua\0"))
local events,request=worker("polina",{["test-job.txt"]="OPITest/OpiSplitTests/Tar/OpiOsWinRu"})
assert(request=="os Tar" and not events:find("ack"))
events,request=worker("vitaly",{["yaxunit.txt"]="server"},{edited=true,translate=true,addin=true})
assert(request=="1c all" and events:find("translate%-dict") and events:find("publish%-addins overlay"))
-- CDEK #126: stage the edited report, never unrelated files from main.
do
    local report="ci/alpaca/lib/gitlab-reports.lua"
    local other="ci/alpaca/checkout.lua"
    local feelings="ci/alpaca/agents/nikita/feelings.txt"
    local files={[report]="main",[other]="overlay",[feelings]="old"}
    local staged,hidden=false,false
    local branch=""
    local a={out=base.out,is_feelings=base.is_feelings,trim=base.trim,redact=function(t)return t end,
        read=function(p)return files[p] end,write=function(p,v)files[p]=v end,
        temp=function()return "memory" end,
        run=function(cmd)
            if cmd[2]=="diff" then return 0 end
            assert(cmd[#cmd]==report and cmd[2]=="update-index")
            if cmd[3]=="--add" then staged=cmd[6]=="abc" end
            if cmd[3]=="--skip-worktree" then hidden=true end
            return 0
        end,
        capture=function(cmd)
            if cmd[2]=="diff" then return branch,0 end
            if cmd[2]=="cat-file" then return "previous work",0 end
            if cmd[3]=="-rz" then return table.concat({report,other,feelings},"\0"),0 end
            if cmd[2]=="ls-tree" then return "100644 blob abc",0 end
            assert(cmd[2]=="hash-object" and files.memory=="fix" and files[report]=="main")
            return "abc",0
        end}
    local script=assert(loadfile("ci/alpaca/lib/nikita-overlay.lua"))
    setfenv(script,setmetatable({os={remove=function(p)files[p]=nil end}},{__index=_G}))
    local restore=script()(a)
    files[report],files[feelings]="fix","new"
    restore()
    assert(staged and hidden and files[report]=="main" and files[feelings]=="new")
    branch=report
    staged=false
    files[base.out.."/task.md"]="task"
    restore=script()(a)
    local copy=base.out.."/branch/"..report
    assert(files[copy]=="previous work" and files[base.out.."/task.md"]:find(copy,1,true))
    files[copy]="fix"
    restore()
    assert(staged and files[report]=="main")
    restore=script()(a)
    files[report]="overwrite"
    assert(not pcall(restore) and files[report]=="main")
end
-- Exercise the Env commit without invoking Git or writing either checkout.
do
    local sent,pushed,linked,retry=false,false,false,false
    local a=setmetatable({
        issue=function()return "129" end,branch=function()return "alpaca/129" end,
        env=function(key)return ({ALPACA_AGENT="nikita",CI_ENVIRONMENT_NAME="alpaca-nikita",ALPACA_GITLAB_TOKEN="test-credential"})[key] or "" end,
        mkdirs=function()end,isdir=function()return true end,
        read=function()return "message" end,write=function(path,value)
            if path==base.out.."/env-mr.txt" then linked=value=="17" end
        end,redact=function(s)return s,0 end,
        redact_changes=function()end,capture=function()return "",0 end,
        run=function(cmd)
            if cmd[2]=="-C" then
                if cmd[#cmd-2]=="push" then
                    assert(cmd[#cmd]=="HEAD:refs/heads/alpaca/129" and cmd[#cmd-1]=="http://127.0.0.1:8929/main/openintegrations-env.git")
                    assert(not table.concat(cmd," "):find("test-credential",1,true))
                    pushed=true
                end
                if cmd[4]=="diff" then
                    if retry and cmd[5]=="--cached" then return 0 end
                    return 1
                end
                if cmd[4]=="commit" then
                    assert(cmd[5]=="-F" and cmd[6]==base.abspath(base.out.."/commit-msg.txt"))
                    sent=true
                end
            end
            return 0
        end
    },{__index=base})
    local script=assert(loadfile("ci/alpaca/commit-push.lua"))
    setfenv(script,setmetatable({arg={[0]="ci/alpaca/commit-push.lua"},print=function()end,os={exit=function(code)error(code,0)end},
        dofile=function(path)
            if path:match("/alpaca.lua$") then return a end
            if path:match("/gitlab.lua$") then return function(_,envProject)
                if not envProject then return {} end
                return {open=function()
                    return retry and {{headRefName="alpaca/129",baseRefName="main",number=17}} or {}
                end,create=function(branch)
                    assert(pushed and branch=="alpaca/129")
                    return 17
                end}
            end end
            return real(path)
        end},{__index=_G}))
    local ok,code=pcall(script)
    assert(not ok and code==2 and sent and pushed and linked,tostring(code))
    sent,pushed,linked,retry=false,false,false,true
    ok,code=pcall(script)
    assert(not ok and code==2 and not sent and not pushed and linked,tostring(code))
end
print("Five agent worker scenarios passed")
