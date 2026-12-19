-- The protected watcher can read issues. Only its short-lived job token triggers CI.
local O=dofile("ci/lib/os.lua")
local A=dofile("ci/alpaca/lib/alpaca.lua")
local env=O.env
local mode=env("OPI_MODE")
assert((mode=="agents" or mode=="watch") and env("CI_JOB_NAME")=="AlpacaWatch")
assert(env("CI_COMMIT_REF_PROTECTED")=="true" and env("CI_COMMIT_BRANCH")=="main")
local function pending(id,issue)
    local G=dofile(A.lib.."/gitlab.lua")(A)
    local title="Alpaca · "..id.." · #"..issue.." · agent"
    local done={success=true,failed=true,canceled=true,skipped=true}
    for _,p in ipairs(G.api("/pipelines?source=pipeline&per_page=100")) do
        if (p.name==title or (type(p.name)=="string" and p.name:match("^Alpaca · %a+ · #"..issue.." · agent$"))) and not done[p.status] then return p.id end
    end
end
local function start(inputs)
    local token=env("CI_JOB_TOKEN")
    assert(token~="" and env("CI_PROJECT_ID"):match("^%d+$"))
    local file=O.temp("trigger")
    local args={"curl","--silent","--show-error","--fail","--max-time","45",
        "--form","token=<"..file,"--form-string","ref=main"}
    for key,value in pairs(inputs) do
        args[#args+1]="--form-string"
        args[#args+1]="inputs["..key.."]="..value
    end
    args[#args+1]=env("CI_API_V4_URL").."/projects/"..env("CI_PROJECT_ID").."/trigger/pipeline"
    O.write(file,token)
    local ok,body,code=pcall(O.capture,args)
    assert(os.remove(file))
    assert(ok and code==0,"Cannot dispatch "..inputs.mode)
    local result=A.json.decode(body)
    return assert(result.id)
end
local function dispatch(id,issue,note,check)
    assert(id:match("^[a-z]+$") and issue:match("^[1-9]%d*$"))
    assert(note=="" or (id=="nikita" and note:match("^i(%d+)_%d+$")==issue))
    if not check then
        local existing=pending(id,issue)
        if existing then print("Already queued in pipeline "..existing); return false end
    end
    local pipeline=start({mode=check and "agent-check" or "agent",agent=id,issue=issue,
        maintenance_note=note~="" and note or nil})
    print("Dispatched "..id.." for issue "..issue.." in pipeline "..pipeline)
    return true
end
if mode=="watch" and env("SELECTED_AGENT")~="all" then
    return dispatch(A.agent(env("SELECTED_AGENT")).id,env("CHECK_ISSUE"),"",true)
end
assert(O.run({"lua","ci/alpaca/watch.lua"})==0,"Mention scan failed")
if mode=="watch" then return end
local release=A.out.."/release-trigger.properties"
if O.isfile(release) then
    local version=assert(O.read(release):match("^version=(%d+%.%d+%.%d+)%s*$"))
    print("Continuing release "..version.." in pipeline "..start({mode="release-step",release_version=version}))
    return
end
local count=0
for _,agent in ipairs(A.agents()) do
    local path=A.out.."/trigger-"..agent.id..".properties"
    if O.isfile(path) then
        local data=O.read(path)
        local reason=data:match("reason=(%w+)")
        assert(reason=="comments" or reason=="review" or reason=="maintenance")
        local note=reason=="maintenance" and assert(data:match("comment=(i%d+_%d+)")) or ""
        if dispatch(agent.id,assert(data:match("issue=(%d+)")),note,false) then count=count+1 end
    end
end
print("Agent pipelines started: "..count)
