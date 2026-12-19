-- Parent pipeline only. Child artifacts are not visible to a later trigger job.
local A=dofile("ci/alpaca/lib/alpaca.lua")
local agent=A.env("VERIFY_AGENT")
assert(agent=="vitaly" or agent=="polina")
assert(A.env("CI_COMMIT_BRANCH")=="main" and A.env("CI_COMMIT_REF_PROTECTED")=="true")
assert(A.env("CI_JOB_NAME")=="Collect_"..agent)
local token=A.env("CI_JOB_TOKEN")
assert(token~="" and not token:find("[\r\n]"),"Missing CI_JOB_TOKEN")
local root=A.env("CI_API_V4_URL").."/projects/"..A.env("CI_PROJECT_ID")
local function api(path, asText)
    local out,header=A.temp("gl"),A.temp("headers")
    local args={"curl","-sS","--noproxy","*","--max-time","60","-H","@-","-D",header,"-o",out,"-X","GET",root..path}
    local pipe=assert(io.popen(A.windows and ('"'..A.argv(args)..'"') or A.argv(args),"w"))
    pipe:write("JOB-TOKEN: "..token.."\n")
    pipe:close()
    local raw,headers=A.read(out) or "",A.read(header) or ""
    os.remove(out);os.remove(header)
    local status=0
    for s in headers:gmatch("HTTP/%S+%s+(%d%d%d)") do status=tonumber(s) end
    if asText and status==404 then return nil end
    assert(status>=200 and status<300,"GitLab GET "..path.." HTTP "..status)
    if asText then return raw end
    return A.decode(raw,"GitLab "..path)
end
local function list(path)
    local all={}
    for page=1,20 do
        local rows=api(path..(path:find("?",1,true) and "&" or "?").."per_page=100&page="..page)
        for _,row in ipairs(rows) do all[#all+1]=row end
        if #rows<100 then return all end
    end
    error("GitLab pagination limit")
end
local child
for _,bridge in ipairs(list("/pipelines/"..A.env("CI_PIPELINE_ID").."/bridges")) do
    if (bridge.name=="AlpacaWrite" or bridge.name=="agent") and type(bridge.downstream_pipeline)=="table" then
        child=bridge.downstream_pipeline.id
    end
end
assert(child,"Missing agent child pipeline")
local jobs={}
for _,job in ipairs(list("/pipelines/"..child.."/jobs")) do jobs[job.name]=job.id end
local session=assert(jobs["Alpaca_"..agent],"Missing Alpaca job")
local verify=assert(jobs["Verify_"..agent],"Missing Verify job")
local yaml=assert(api("/jobs/"..verify.."/artifacts/pipeline.yml",true),"Missing pipeline.yml")
assert(yaml:find("workflow:",1,true) or yaml:find("Idle:",1,true),"Invalid verification pipeline")
A.write("pipeline.yml",yaml)
A.write("verification.txt",assert(api("/jobs/"..session.."/artifacts/verification.txt",true),"Missing verification.txt"))
local claim=api("/jobs/"..session.."/artifacts/claim.json",true)
if claim then A.write("claim.json",claim) end
print("Collected verification for "..agent.." from pipeline "..child)
