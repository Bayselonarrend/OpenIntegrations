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
local function idle()
    A.write("verification.txt","none")
end
local state=call("issue-open")
if state==3 and not check then return idle() end
assert(state==0,"Expected open issue")
if not check then
    assert(A.env("OPI_MODE")=="agents")
    run("checkout")
end
run("ensure-pr","--lookup")
local mr=A.trim(A.read(A.out.."/pr.txt") or ""):match("^%d+$")
if not check then
    local claim=call("react-eyes")
    if claim==2 then return idle() end
    assert(claim==0,"Cannot claim mention")
    if mode=="review" and not mr then
        A.write(A.out.."/comment.md","Для ревью нужен открытый MR. Позовите меня после его создания.")
        run("comment-pr",A.out.."/comment.md","issue")
        return
    end
    run("began")
end
run("clear-outputs")
A.write(A.out.."/mode.txt",mode)
run("prepare-task",mode)
assert(#A.read(A.out.."/task.md")>0)
if check then
    print("Prepared "..agent.id.." / "..mode..". Read-only check complete.")
    return
end
run("lease","acquire")
local ok,err=pcall(function()
    run("prepare-mcp")
    -- Keep job credentials out of model processes.
    assert(A.exec("set ALPACA_GITLAB_TOKEN=& set CI_JOB_TOKEN=& set CI_REPOSITORY_URL=& set GPGKEY=& lua ci/alpaca/run-t3.lua ci/alpaca/out/task.md")==0,"T3 failed")
end)
local scrub=call("scrub-t3")
run("lease","release")
assert(ok,err)
assert(scrub==0,"T3 cleanup failed")
if mode=="review" or mode=="analyze" then
    run("restore-tree")
    if mode=="review" and A.trim(A.read(A.out.."/verdict.txt") or "")=="approve" then
        run("approve-pr")
        return
    end
else
    if mode=="pipelines" then run("ci-files")
    elseif mode=="confirm" then run("polina-files")
    else run("drop-author-tests") end
    local committed=call("commit-push")
    assert(committed==0 or committed==2,"Cannot commit agent changes")
    if committed==0 then run("ensure-pr") end
    local request="none"
    if (mode=="edit" or mode=="confirm") and (committed==0 or A.isfile(A.out.."/run-tests.txt")) then
        local C=dofile(A.lib.."/changes.lua")(A)
        local rows=C.read()
        local selected=C.pick(rows,true) or C.full
        local library=selected:match("/OpiSplitTests/([%w_]+)/") or "all"
        local platform=(A.read(A.out.."/verification.txt") or ""):match("^server") and "1c" or "os"
        request=platform.." "..library
    end
    A.write("verification.txt",request)
end
if A.isfile(A.out.."/comment.md") then run("comment-pr",A.out.."/comment.md","discussion") end
if A.isfile(A.out.."/issue-reply.md") then run("comment-pr",A.out.."/issue-reply.md","issue") end
