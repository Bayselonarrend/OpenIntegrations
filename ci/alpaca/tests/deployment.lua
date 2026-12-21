-- Native GitLab notes and an in-memory stand. Never contact Docker or the live checkout.
local A=dofile("ci/alpaca/lib/alpaca.lua")
local H=dofile(A.lib.."/human.lua")(A)
local M=dofile(A.lib.."/maintenance.lua")(A)
local D=dofile(A.lib.."/deployment.lua")(A)
local nikita=A.agent("nikita")
local owner={id=1,username="bayselonarrend"}
local sha,base=string.rep("a",40),string.rep("b",40)
local mr={state="merged",merge_user=owner,target_branch="main",source_branch="alpaca/42",
    source_project_id=3,target_project_id=3,merged_at="2026-12-22T10:01:00Z",merge_commit_sha=sha}
local env={api=function(path) assert(path=="/merge_requests/7");return mr end}
local notes={}
local G=dofile(A.lib.."/gitlab.lua")(A)
local T=dofile(A.lib.."/targets.lua")(A)
local eyes,paused=false,false
G.view=function()return {state="OPEN"} end
G.list=function()return eyes and {{name="eyes",user={username=nikita.login}}} or {} end
G.notes=function()return notes end
G.api=function(path,method,data)
    if method=="POST" then assert(not eyes and data.name=="eyes");eyes=true
    else assert(method=="PUT");paused=data.add_labels~=nil end
end
G.comment=function(_,issue,body,internal)
    assert(internal and tostring(issue)=="42")
    local at="2026-12-22T10:00:0"..#notes.."Z"
    notes[#notes+1]={id=#notes+1,body=body,internal=true,user={username=nikita.login,id=4},created_at=at,updated_at=at}
    return notes[#notes]
end
H.deploy(G,42,nikita,"7","vitaly")
local stamps=T.stamps(42,0)
assert(D.pending(stamps) and paused)
assert(D.trigger(stamps,env.api)=="i42_1")
assert(not D.trigger(stamps,function()return {state="opened"} end))
assert(not D.trigger(stamps,function()error("HTTP 503") end))
assert(D.trigger(stamps,function()error("HTTP 403") end)=="i42_1")
stamps.waiting.eyes={nikita.login}
assert(not D.pending(stamps))
stamps.waiting.eyes={}
local now=os.time()
local at=os.date("!%Y-%m-%dT%H:%M:%SZ",now)
local admin={id="i42_9",body="@NikitaTheAlpaca /admin проверить nginx",ownerId=1,login=owner.username,
    nativeIssue=true,unedited=true,kind="human",at=at}
stamps[2]=admin
assert(M.directive(stamps,nikita)==admin and M.task(admin,now))
assert(not A.latest_directive(stamps,nikita))
admin.unedited=false
assert(not M.task(admin,now))
local function rejected(key,value)
    local original=mr[key]
    mr[key]=value
    local ran=false
    local ok=pcall(D.apply,env,42,stamps.waiting,function()ran=true end)
    assert(not ok and not ran)
    mr[key]=original
end
rejected("state","opened")
rejected("merge_user",{id=4,username="bayselonarrend"})
rejected("target_branch","dev")
rejected("source_branch","alpaca/43")
rejected("source_project_id",4)
rejected("merged_at","2026-12-21T10:00:00Z")
rejected("merge_commit_sha","main")

local function scenario(opt)
    local head,generation,merges,resets=base,0,0,0
    local a=setmetatable({},{__index=A})
    a.env=function(k)return ({ALPACA_AGENT="nikita",CI_ENVIRONMENT_NAME="alpaca-nikita",ALPACA_GITLAB_TOKEN="mock"})[k] or "" end
    local sites="edge/nginx/conf.d/sites.conf"
    a.capture=function(args)
        local cmd=table.concat(args," ")
        if args[1]=="docker" then
            if args[2]=="inspect" then return '[{"Type":"bind","Source":"/env/edge/nginx/conf.d","Destination":"/etc/nginx/conf.d","RW":false}]',0 end
            assert(args[2]=="top")
            return (100+generation).." nginx: worker process",0
        elseif args[1]=="curl" then
            if cmd:find("minio",1,true) then return "",0 end
            local fixed=head==sha and not opt.bad
            return A.json.encode({url=(fixed and "https" or "https,https").."://bin.openintegrations.dev/get"}),0
        end
        assert(args[1]=="git")
        if cmd:find("rev-parse --show-prefix",1,true) then return "",0
        elseif cmd:find("branch --show-current",1,true) then return "main",0
        elseif cmd:find("status --porcelain",1,true) then return opt.dirty and " M file" or "",0
        elseif cmd:find("rev-parse HEAD",1,true) then return head,0
        elseif cmd:find("fetch --no-tags",1,true) then return "",0
        elseif cmd:find("rev-parse "..sha.."^1",1,true) then return opt.stale and sha or base,0
        elseif cmd:find("diff --name-only",1,true) then return sites.."\n"..(opt.extra or ".agents/knowledge/stand.md"),0
        elseif cmd:find("ls-tree",1,true) then return "100644 blob abc",0
        elseif cmd:find("diff -U0",1,true) then return "@@\n-  proxy_set_header X-Forwarded-Proto https;",0
        elseif cmd:find("merge --ff-only",1,true) then head=sha;merges=merges+1;return "",0
        elseif cmd:find("reset --keep",1,true) then head=base;resets=resets+1;return "",0 end
        error(cmd)
    end
    a.run=function(args)
        if args[1]=="docker" then
            if args[5]=="-t" and opt.invalid and head==sha then return 1 end
            if args[6]=="reload" and not opt.stuck then generation=generation+1 end
        end
        return 0
    end
    local ok,err=pcall(D.apply,env,42,stamps.waiting,dofile(A.lib.."/edge.lua")(a))
    assert(ok==not next(opt),tostring(err))
    if opt.dirty or opt.stale or opt.extra then assert(merges==0 and resets==0)
    elseif ok then assert(merges==1 and head==sha and generation==1)
    else assert(merges==1 and resets==1 and head==base and err.reason) end
end
scenario({})
scenario({dirty=true})
scenario({stale=true})
scenario({extra="edge/docker-compose.yml"})
scenario({invalid=true})
scenario({bad=true})
scenario({stuck=true})

local real=dofile
local calls=0
A.env=function(k)return ({ALPACA_ISSUE="42",COMMENT="i42_1"})[k] or "" end
dofile=function(path)
    if path:match("/gitlab.lua$") then return function(_,stand)return stand and env or G end end
    if path:match("/edge.lua$") then return function()return function()calls=calls+1 end end end
    return real(path)
end
assert(D.execute() and calls==1 and not paused)
local after=T.stamps(42,0)
assert(not after.waiting and A.latest_directive(after,A.agent("vitaly")).id=="i42_2")
assert(D.execute() and calls==1)
notes,eyes={},false
H.deploy(G,42,nikita,"7","polina")
mr.state="closed"
assert(not pcall(D.execute) and paused and calls==1)
assert(notes[2].body:find("@bayselonarrend",1,true) and not D.pending(T.stamps(42,0)))
dofile=real
print("Env maintenance checks passed")
