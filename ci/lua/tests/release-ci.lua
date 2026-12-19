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
