local A=dofile("ci/alpaca/lib/alpaca.lua")
local translate=dofile(A.lib.."/release-ci.lua")
local checklist=A.decode(A.read("service/release-checklist.json"),"release")
local state={branch="release/2.4.0",mergedSha=string.rep("a",40),gitlab={package=106}}
local seen={}
for _,step in ipairs(checklist.steps) do
    local plan=translate(step,state)
    if step.kind=="tests" then
        assert(#plan==16)
        for _,test in ipairs(plan) do
            assert(test.mode=="tests" and test.release_job=="106" and test.library=="all")
            local k=test.suite..test.language
            assert(not seen[k],k)
            seen[k]=true
        end
    elseif step.kind=="jenkins" or step.kind=="publish" then
        assert(#plan==1)
        local job=plan[1]
        if step.id=="initial-build" then assert(job.rebuild_addins and job.upload_artifacts and not job.skip_db_update) end
        if step.id=="release-build" then assert(job.mode=="package" and job.branch==state.branch and job.upload_artifacts) end
        if step.kind=="publish" then assert(job.mode=="publish" and job.release_job=="106") end
    else assert(#plan==0) end
end
assert(not pcall(translate,{kind="jenkins",job="unknown"},state))
assert(not pcall(translate,{kind="tests",jobs={"invalid"}},state))
print("Release checklist mapped: "..#checklist.steps)

-- No HTTP requests, notes or publish jobs in this test.
local notes,posted,played,cancelled={},0,0,0
local pipeline={id=74,status="manual",name="publish",ref="main",source="api",user={id=3},
    web_url="https://example.invalid/74",sha=state.mergedSha}
local G={}
function G.api(path,method)
    if path=="/pipelines/74" then assert(not method);return pipeline end
    assert(method=="POST")
    if path=="/jobs/85/play" then played=played+1
    elseif path=="/pipelines/74/cancel" then cancelled=cancelled+1
    else error(path) end
end
function G.list(path)
    assert(path=="/pipelines/74/jobs")
    return {{id=85,status="manual",name="ConfirmRelease",pipeline={id=74}}}
end
function G.notes(mr,id) assert(not mr and id==61);return notes end
local approve="@KseniaTheAlpaca /release approve 2.4.0 publish 74"
function G.comment(mr,id,text)
    assert(not mr and id==61 and text:find(approve,1,true))
    posted=posted+1
    return {created_at="2026-01-01T00:00:00.100Z"}
end
local gate=dofile(A.lib.."/release-approval.lua")(A,G)
local step={id="publish",title="Release"}
state.version="2.4.0"
state.issue=61
state.gitlab={automatic=true,step="publish",runs={job1=74}}
local function confirm() return gate.confirm(state,step,pipeline,{mode="publish"},function() end) end
local function reply(body,who,at)
    notes={{author={login=who or "bayselonarrend"},body=body,createdAt=at or "2026-01-01T00:00:01.000Z"}}
end
assert(gate.ready(state,step) and confirm()=="waiting" and posted==1)
assert(not gate.ready(state,step) and confirm()=="waiting" and posted==1)
reply(approve,"external")
assert(not gate.ready(state,step))
reply(approve,nil,"2026-01-01T00:00:00.099Z")
assert(not gate.ready(state,step))
for _,invalid in ipairs({"publish 73","initial-build 74","publish 74 extra"}) do
    reply(approve:gsub("publish 74",invalid),nil)
    assert(not gate.ready(state,step) and confirm()=="waiting")
end
reply(approve)
pipeline.user.id=4
assert(not pcall(confirm))
assert(not pcall(function()
    gate.confirm(state,{id="initial-build",title="Build"},pipeline,{mode="build",upload_artifacts=true},function() end)
end))
pipeline.user.id=3
assert(gate.ready(state,step) and confirm()=="played" and played==1)
pipeline.status="running"
assert(not gate.ready(state,step))
pipeline.status="success"
assert(gate.ready(state,step))
pipeline.status="manual"
reply((approve:gsub("approve","stop")))
assert(confirm()=="stop" and cancelled==1 and played==1)
print("Issue approval checks passed")
