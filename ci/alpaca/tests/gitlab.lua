-- GitLab worker decision and completion regression cases. No network or checkout.
local A=dofile("ci/alpaca/lib/alpaca.lua")
local files={}
local env={CI_PIPELINE_ID="30",CI_JOB_NAME="Finish_polina",CI_COMMIT_BRANCH="main",
    CI_COMMIT_REF_PROTECTED="true",CI_PIPELINE_SOURCE="pipeline",ALPACA_AGENT="polina",ALPACA_ISSUE="65",CI_ENVIRONMENT_NAME="alpaca-polina"}
A.env=function(k) return env[k] or "" end
A.read=function(path) return files[path] end
A.capture=function() return "",1 end
local CI=dofile(A.lib.."/agent-ci.lua")(A)
local function put(k,v) files[A.out.."/"..k..".txt"]=v end
assert(CI.request("confirm",false,"")=="none")
put("test-job","OPITest/OpiSplitTests/Tar/OpiOsWinRu")
assert(CI.request("confirm",false,"")=="os Tar")
put("yaxunit","server")
assert(CI.request("confirm",false,"")=="1c Tar")
put("test-job",nil)
assert(CI.request("edit",true,"")=="1c all")
put("yaxunit",nil)
assert(CI.request("confirm",false,"@RuslanTheAlpaca")=="os all")
put("test-job","bad")
assert(not pcall(CI.request,"confirm",false,""))
assert(A.nikita_path(".gitlab-ci.yml"))
local sha=string.rep("a",40)
local claim={id="i65_17",issue="65",mr="7",agent="polina",attempt=1,head=sha,began="2026"}
local status,head,posted,ack="success",sha
local G=dofile(A.lib.."/gitlab.lua")(A)
G.notes=function() return {} end
G.view=function() return {headRefOid=head} end
G.list=function(path)
    if path=="/pipelines/30/bridges" then return {{name="Build_polina",downstream_pipeline={id=31},status=status}} end
    if path:match("/diff$") then return {} end
    assert(path=="/pipelines/31/jobs")
    return {{id=42,name="Commit",status=status}}
end
G.api=function(path,method)
    if method=="POST" then assert(path=="/issues/65/notes/17/award_emoji");ack=true;return end
    if path=="/pipelines/31" then return {status=status} end
    if path:match("/repository/commits/") then return {parent_ids={}} end
    assert(path=="/jobs/42/artifacts/generated.env")
    return "OPI_REVISION="..sha.."\n"
end
G.comment=function(mr,id,text) assert(mr and id=="7");posted=text end
local function finish()
    posted,ack=nil,false
    files["claim.json"]=A.json.encode(claim)
    files["verification.txt"]="os Tar"
    local script=assert(loadfile("ci/alpaca/gitlab-finish.lua"))
    setfenv(script,setmetatable({dofile=function(path)
        if path:match("/alpaca.lua$") then return A end
        return dofile(path)
    end},{__index=_G}))
    script()
end
finish()
assert(ack and posted:find("@RuslanTheAlpaca") and posted:find(sha))
head=string.rep("b",40)
finish()
assert(ack and not posted:find("@RuslanTheAlpaca"))
status="failed"
finish()
assert(not ack and posted:find("alpaca%-retry"))
claim.attempt=3
finish()
assert(ack and posted:find("@bayselonarrend"))
print("GitLab verification, retry, stale SHA and handoff checks passed")
