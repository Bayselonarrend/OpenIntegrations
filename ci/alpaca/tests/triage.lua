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
issues[1].labels={"opi-triage","waiting-for-human"}
assert(not queue({active=0,sha=string.rep("b",40)},rows) and #issues==1 and #notes==1)
issues[1].state="closed"
assert(not queue(group,rows) and #issues==1 and #notes==1)
local groupCauses=dofile("ci/alpaca/lib/triage-causes.lua")
local traces={
    [1]="Connection refused [::ffff:192.168.65.254]:443 secret",
    [2]="Connection refused [::ffff:192.168.65.254]:443",
    [3]="Connection refused 127.0.0.1:4430",
    [4]='time | RefreshToken\n{"error":"invalid_grant"}',
    [8]='time | GetTokenByCode\n{"error":"invalid_grant"}\ntime | RefreshToken\n{"access_token":"secret"}',
    [5]="Connection refused 127.0.0.1:3306",
    [6]="127.0.0.1:5432 error connecting to server"
}
local fake={api=function(path,method,data,optional,raw)
    assert(raw and optional and method=="GET" and not data)
    return traces[tonumber(path:match("^/jobs/(%d+)/trace$"))]
end}
local function sample(lib,...)
    local row={lib=lib,jobs={}}
    for _,id in ipairs({...}) do
        table.insert(row.jobs,{name="os_deb_ru_"..lib,id=id,pipeline=9,methods={}})
    end
    return row
end
local cases=groupCauses(fake,{sample("S3",1,3),sample("ReportPortal",2),
    sample("GoogleSheets",4),sample("GoogleDrive",4),sample("Other",4),
    sample("MySQL",5),sample("PostgreSQL",6),sample("NoTrace",7)})
local counts={}
for _,r in ipairs(cases) do
    counts[r.lib]=#r.jobs
    assert(not T.summary(r):find("secret"))
end
assert(counts.EdgeHTTPS==2 and counts.S3==1 and counts.GoogleOAuth==2)
assert(counts.LinuxLoopback==2 and counts.Other==1 and counts.NoTrace==1)
assert(groupCauses(fake,{sample("S3",1,2)})[1].lib=="S3")
local google={sample("GoogleSheets",8),sample("GoogleDrive",8)}
assert(#groupCauses(fake,google)==2)
traces[8]=traces[8].."\nThe passed service account data is not valid JSON"
assert(groupCauses(fake,google)[1].lib=="GoogleServiceJSON")
local opaque={}
for i=1,5 do opaque[i]={lib="Lib"..i,jobs={{name="1cf_ru_Lib"..i,id=i,pipeline=10}}} end
assert(groupCauses(fake,opaque)[1].lib=="OneCFile")
-- Verification on a task branch must not create a new main failure for its own issue.
local function verification(agent)
    local child={id=999,project_id=1,ref="main",source="parent_pipeline",sha=sha,status="failed"}
    local parent={id=995,name="Alpaca · "..agent.." · #130 · agent",ref="main",source="pipeline",status="failed",sha=sha}
    local source={iid=130,description="<!-- opi-triage "..string.rep("b",40).." S3 -->",author=owner,state="closed"}
    local paused={iid=129,description="<!-- opi-triage "..string.rep("b",40).." HTTP -->",
        author=owner,state="opened",labels={"waiting-for-human"}}
    issues,notes={source,paused},{}
    local env={path=G.path,comment=G.comment}
    local bridge={name="Build_"..agent,downstream_pipeline=child}
    function env.list(path)
        if path:find("/pipelines?name=tests",1,true) then return {} end
        if path:find("/pipelines?source=pipeline",1,true) then
            return {parent,{name="Alpaca · nikita · #130 · agent",source="pipeline",ref="main",status="failed",sha=sha},
                {name=parent.name,source="web",ref="main",status="failed",sha=sha}}
        end
        if path=="/pipelines/995/bridges" then return {bridge} end
        if path=="/pipelines/999/jobs?scope=failed" then
            local jobs={}
            for i,name in ipairs({"Prepare","SaveTestData","os_ru_S3","os_ru_HTTP","os_ru_Dropbox","os_ru_NoReport","os_ru_Runner"}) do
                jobs[i]={id=i,name=name,status="failed",failure_reason=i==7 and "runner_system_failure" or "script_failure"}
            end
            return jobs
        end
        return G.list(path)
    end
    function env.api(path,...)
        if path=="/pipelines/999/test_report" then
            local cases={}
            for i,lib in ipairs({"S3","HTTP","Dropbox","Runner"}) do
                cases[i]={classname="os.ru."..lib,name="Test_"..lib,status="failed"}
            end
            return {test_suites={{test_cases=cases}}}
        end
        if path=="/issues/42" then return issues[3] end
        return G.api(path,...)
    end
    local scan=dofile("ci/alpaca/lib/triage.lua")(env)
    local publish=dofile("ci/alpaca/lib/triage-issues.lua")(env,scan)
    local groups=scan.groups("2026-12-20")
    assert(#groups==1 and groups[1].issue==130)
    local g=groups[1]
    local rows=scan.collect(g)
    assert(#rows==3 and publish(g,rows) and not publish(g,rows))
    assert(#issues==3 and #notes==1 and issues[3].title:find("Dropbox"))
    assert(issues[3].description:find("alpaca/130") and notes[1].body:find("pipeline #999") and notes[1].body:find("job #5"))
    child.project_id=2
    assert(#scan.collect(g)==0)
    child.project_id=1
    child.sha=string.rep("b",40)
    assert(#scan.collect(g)==0)
    child.sha=sha
    bridge.name="AlpacaWrite"
    assert(#scan.collect(g)==0)
end
verification("vitaly")
verification("polina")
print("Triage checks passed")
