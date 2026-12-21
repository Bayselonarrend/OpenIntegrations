local sha=string.rep("a",40)
local G={}
local issues,notes={},{}
local owner={id=3,username="KseniaTheAlpaca"}
function G.list(path)
    if path:match("^/pipelines%?") then
        return {{id=1,ref="main",sha=sha,source="api",name="tests",status="failed"},
            {id=2,ref="main",sha=sha,source="web",name="tests",status="running"},
            {id=3,ref="main",sha=sha,source="pipeline",name="tests",status="failed"}}
    end
    if path=="/pipelines/1/bridges" then
        return {{name="tests",downstream_pipeline={id=5,ref="main",sha=sha,status="failed"}}}
    end
    if path=="/pipelines/5/jobs?scope=failed" then
        return {{id=11,name="cli_deb_ru_S3",status="failed"},{id=12,name="1c_en_S3",status="failed"},
            {id=13,name="1c_en_MySQL",status="failed",failure_reason="server_timeout_running"}}
    end
    if path:match("^/issues%?") then return issues end
    assert(path=="/issues/42/notes")
    return notes
end
function G.api(path,method,data)
    if path=="/pipelines/5/test_report" then
        return {test_suites={{test_cases={
            {classname="cli_deb.ru.S3",name="Test_1",status="failed",system_output="secret"},
            {classname="cli_deb.ru.S3",name="@VitalyTheAlpaca",status="error"},
            {classname="1c.en.S3",name="S3",status="failed"}}}}}
    end
    if path=="/issues/42" then return issues[1] end
    assert(path=="/issues" and method=="POST" and data.confidential and data.labels=="opi-triage")
    data.author=owner
    data.iid=42
    data.state="opened"
    table.insert(issues,data)
    return data
end
function G.path(mr,iid) assert(not mr and iid==42) return "/issues/42" end
local broken=true
function G.comment(mr,iid,body,internal)
    assert(not mr and iid==42 and internal and body:find("@PolinaTheAlpaca",1,true))
    if broken then error("note failed") end
    table.insert(notes,{body=body,author=owner})
end
local T=dofile("ci/alpaca/lib/triage.lua")(G)
local queue=dofile("ci/alpaca/lib/triage-issues.lua")(G,T)
local group=T.groups("2026-12-20")[1]
assert(group.active==1 and #group.failed==1)
local rows=T.collect(group)
assert(#group.interrupted==1 and group.interrupted[1]==13)
assert(#rows==1 and #rows[1].jobs==2 and #rows[1].jobs[2].methods==0)
local summary=T.summary(rows[1])
assert(summary:find("Test_1") and not summary:find("secret") and not summary:find("@"))
assert(not pcall(queue,group,rows) and #issues==0)
group.active=0
assert(not pcall(queue,group,rows) and #issues==1)
broken=false
assert(queue(group,rows) and not queue(group,rows))
issues[1].state="closed"
assert(not queue(group,rows) and #issues==1 and #notes==1)
print("Triage checks passed")
