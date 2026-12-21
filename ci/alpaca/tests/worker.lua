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
    local function command(args)
        if args[1]=="oscript" then
            translations=translations+1
            if opt.translate and translations==1 then return 111 end
            return 0
        end
        local name=assert(args[2]:match("([^/]+)%.lua$"))
        event(name)
        if name=="ensure-pr" then out("pr.txt",args[3] and opt.pending and "pending" or "7") end
        if name=="react-eyes" then out("directive.json",base.json.encode({id="i65_10",nikitaSeen=opt.seen}));out("attempt.txt","1") end
        if name=="comment-pr" and args[5] then
            assert(args[5]=="i65_10")
            event(args[4]..args[6].." "..files[args[3]])
        elseif name=="comment-pr" and args[4]=="internal" then
            assert(files[args[3]]:find("@NikitaTheAlpaca",1,true))
            event("diagnose")
        end
        if name=="newer-mention" then return opt.newer and 0 or 2 end
        if name=="commit-push" or name=="git-dirty" then return opt.edited and 0 or 2 end
        if name=="prepare-task" then out("task.md","task") end
        if name=="rebuild-changed" and args[3] and not opt.addin then return 3 end
        return 0
    end
    local a={agent=base.agent,agents=base.agents,reacts=base.reacts,mentioned=base.mentioned,
        mentions_agent=base.mentions_agent,issue=function()return "65" end,trim=base.trim,decode=base.decode,
        json=base.json,out=base.out,lib=base.lib,mkdirs=function()end,run=command,
        env=function(k)return env[k] or "" end,write=write,read=function(k)return files[k] end,
        isfile=function(k)return files[k]~=nil end,
        capture=function(args)
            if args[2]=="rev-parse" then return string.rep("a",40),0 end
            return "",1
        end}
    local function mock(p)
        if p:match("/gitlab.lua$") then return function()
            return {
                path=function(mr,iid) assert(not mr and iid=="65");return "/issues/65" end,
                comment=function(mr,iid,body,internal)
                    assert(not mr and iid=="65" and internal and body:find("alpaca-waiting-for-human",1,true))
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
local pair={{target="internal",text="@VitalyTheAlpaca fix"},{target="internal",text="Summary"}}
local multi=worker("nikita",{["failure-triage.txt"]="yes",["messages.json"]=base.json.encode(pair),
    ["comment.md"]=pair[1].text.."\n\n"..pair[2].text})
assert(multi:find("internal1 @VitalyTheAlpaca fix comment-pr internal2 Summary ack",1,true))
assert(not multi:find("private label"))
local triage={["failure-triage.txt"]="yes",["comment.md"]="missing diagnostics"}
assert(worker("polina",triage):find("diagnose ack$"))
assert(worker("polina",triage,{seen=true}):find("private label ack$"))
assert(worker("nikita",triage):find("private label ack$"))
assert(not worker("polina",{["comment.md"]="answer"}):find("diagnose"))
triage["comment.md"]="@VitalyTheAlpaca fix"
assert(worker("polina",triage):find("comment%-pr ack$"))
triage["test-job.txt"]="OPITest/OpiSplitTests/Tar/OpiOsWinRu"
assert(not worker("polina",triage):find("diagnose"))
for _,id in ipairs({"polina","vitaly","nikita","ruslan","ksenia"}) do
    local events,request=worker(id,{["wait-for-human.txt"]="QR"},{edited=true})
    assert(request=="none" and events:find("restore%-tree private label ack$") and not events:find("commit%-push"))
end
local approve={["verdict.txt"]="approve",["comment.md"]="ok"}
assert(worker("ksenia",accept):find("release%-files commit%-push newer%-mention approve%-pr mark%-ready"))
assert(not worker("ksenia",accept,{edited=true}):find("approve%-pr"))
assert(worker("ruslan",approve):find("approve%-pr ack"))
assert(not worker("ruslan",approve,{newer=true}):find("approve%-pr"))
assert(not worker("ruslan",approve,{stale=true}):find("approve%-pr"))
assert(not worker("ruslan",approve,{crash=true}):find("ack"))
assert(worker("nikita",{["open-pr.txt"]="yes"},{pending=true}):find("commit%-push ensure%-pr"))
local events,request=worker("polina",{["test-job.txt"]="OPITest/OpiSplitTests/Tar/OpiOsWinRu"})
assert(request=="os Tar" and not events:find("ack"))
events,request=worker("vitaly",{["yaxunit.txt"]="server"},{edited=true,translate=true,addin=true})
assert(request=="1c all" and events:find("translate%-dict") and events:find("publish%-addins overlay"))
-- Exercise the Env commit without invoking Git or writing either checkout.
do
    local sent=false
    local a=setmetatable({
        issue=function()return "129" end,branch=function()return "alpaca/129" end,
        env=function()return "nikita" end,mkdirs=function()end,isdir=function()return true end,
        read=function()return "message" end,write=function()end,redact=function(s)return s,0 end,
        redact_changes=function()end,capture=function()return "",0 end,
        run=function(cmd)
            if cmd[2]=="-C" then
                if cmd[4]=="diff" then return 1 end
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
        dofile=function(path)if path:match("/alpaca.lua$") then return a end return real(path) end},{__index=_G}))
    local ok,code=pcall(script)
    assert(not ok and code==0 and sent,tostring(code))
end
print("Five agent worker scenarios passed")
