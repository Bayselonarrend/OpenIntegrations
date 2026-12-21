-- Resume one step per invocation. No runner slot or stand lock while waiting for a human or a pipeline.
local A=dofile("ci/alpaca/lib/alpaca.lua")
local G=dofile(A.lib.."/gitlab.lua")(A)
local translate=dofile(A.lib.."/release-ci.lua")
local version=A.env("RELEASE_VERSION")
assert(A.env("GITLAB_CI")=="true" and A.env("CI_JOB_NAME")=="ReleaseStep" and A.env("CI_COMMIT_REF_PROTECTED")=="true")
assert(version:match("^%d+%.%d+%.%d+$"),"Specify release_version")
local prefix=""
local function call(name,...)
    return A.exec(prefix..A.argv({"lua","ci/alpaca/"..name..".lua",...}))
end
local function run(name,...)
    assert(call(name,...)==0,name.." failed")
end
local function release(cmd) run("release-run",cmd,version) end
local function read(name) return A.trim(A.read(A.out.."/"..name) or "") end
local function post()
    if read("comment.md")~="" then
        G.comment(false,assert(tonumber(read("release-issue.txt"))),A.stamp_job(read("comment.md")))
        os.remove(A.out.."/comment.md")
    end
end
A.mkdirs(A.out)
run("release-run","check")
if A.env("CI_PIPELINE_SOURCE")~="pipeline" then
    release("open")
    post()
end
local code=call("release-run","next",version)
if code==2 or code==3 then print("No action pending");return end
assert(code==0,"Cannot determine release step")
local lines=A.lines(read("release-next.txt"))
local action=lines[1]
if action=="ask" then post(); return end
if action=="finished" or action=="cancelled" then post();release("close");return end
local state=A.decode(read("release-state.json"),"release-state")
local step=A.decode(A.read("service/release-checklist.json"),"checklist").steps[tonumber(state.step)]
assert(step.kind==action and state.version==version)
local ci=state.gitlab or {}
state.gitlab=ci
local function save()
    A.write(A.out.."/release-state.json",A.json.encode(state))
    release("ci-save")
end
local function downstream(inputs)
    if ci.step~=step.id then ci.step=step.id;ci.runs={} end
    for i,input in ipairs(inputs) do
        local key="job"..i
        if not ci.runs[key] then
            local p=G.api("/pipeline","POST",{ref="main",inputs=input})
            ci.runs[key]=assert(tonumber(p.id))
            save()
            print("Created pipeline "..p.id.." for "..step.id)
        end
    end
    local pending=false
    for i,input in ipairs(inputs) do
        local id=assert(tonumber(ci.runs["job"..i]))
        local path="/pipelines/"..id
        local p=G.api(path)
        assert(p.ref=="main" and (not step.expectHead or p.sha==state[step.expectHead]),"Unexpected release revision")
        print(step.id.." pipeline "..id.." "..p.status)
        if p.status=="manual" then
            local gate=dofile(A.lib.."/release-approval.lua")(A,G)
            if gate.confirm(state,step,p,input,save)=="stop" then
                release("cancel")
                post()
                release("close")
            end
            return false
        elseif p.status=="failed" or p.status=="canceled" then
            ci.runs["job"..i]=nil
            save()
            release("block")
            G.comment(false,state.issue,"<!-- alpaca -->\n\nОшибка на шаге "..step.id..", pipeline "..id..".\n"..read("release-retry.txt"))
            return false
        elseif p.status~="success" then pending=true
        elseif input.mode=="build" or input.mode=="package" then
            local found
            for _,bridge in ipairs(G.list(path.."/bridges")) do
                if (bridge.name=="BigFloppa" or bridge.name==input.mode) and bridge.downstream_pipeline then
                    for _,job in ipairs(G.list("/pipelines/"..bridge.downstream_pipeline.id.."/jobs")) do
                        if job.name=="OpiRelease" and job.status=="success" then found=job.id end
                    end
                end
            end
            ci.package=assert(found,"Missing OpiRelease job")
            save()
        end
    end
    return not pending
end
if action=="open" then release("open-pr")
elseif action=="merge" then
    local status=call("release-run","merge",version)
    if status==3 then return end
    assert(status==0,"Cannot verify owner merge")
elseif action=="agent" or action=="gate" then
    local agent=A.agent(lines[2])
    local branch=A.lines(read("release-branch.txt"))[1]
    assert(branch=="main" or branch=="release/"..version)
    prefix="set ALPACA_ISSUE="..assert(tonumber(state.issue)).."& set ALPACA_AGENT="..agent.id..
        "& set ALPACA_BRANCH="..branch.."& set ALPACA_REASON=release& set ALPACA_CYCLE=1& set ALPACA_MAX=1& "
    run("clear-outputs")
    A.write(A.out.."/mode.txt","release")
    run("prepare-task","release")
    dofile(A.lib.."/ci-session.lua")(A,run,call,prefix)
    if agent.id=="ksenia" and branch~="main" then
        local committed=call("release-commit")
        assert(committed==0 or committed==2,"Release edit failed")
    else run("restore-tree") end
    local verdict=read("verdict.txt")
    if action=="gate" and verdict~="approve" and verdict~="accept" then
        release("block")
        G.comment(false,state.issue,"<!-- alpaca -->\n\nПроверка не пройдена.\n"..read("release-retry.txt"))
        return
    end
else
    local inputs=translate(step,state)
    assert(#inputs>0,"No pipeline configured")
    if not downstream(inputs) then return end
end
post()
release("done")
