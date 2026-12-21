local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)
local T = dofile(A.lib .. "/targets.lua")(A)
local admin = dofile(A.lib .. "/maintenance.lua")(A)

local function stand_busy()
    for _,job in ipairs(G.list("/jobs?scope=running")) do
        if tostring(job.id)~=A.env("CI_JOB_ID") and job.name~="Plan" then return true end
    end
    return false
end

local function wake_any(agent, stamps, fallback)
    local latest = A.latest_start(agent, stamps) or fallback
    local directive = admin.directive(stamps, agent)
    for _, stamp in ipairs(stamps) do
        if A.wakes(agent, stamp, latest, directive) then return true end
    end
    return false
end

A.rmtree(A.out)
A.mkdirs(A.out)
-- A reused workspace must not dispatch a previous poll again.
os.remove(A.out.."/triggers.txt")
os.remove(A.out.."/release-trigger.properties")
os.remove(A.out.."/release-version.txt")
for _,agent in ipairs(A.agents()) do os.remove(A.out.."/trigger-"..agent.id..".properties") end

local triggered = {}
if not stand_busy() then
    local ready = A.run({ "lua", "ci/alpaca/release-run.lua", "ready" })
    if A.env("GITLAB_CI")=="true" then
        assert(ready==0 or ready==2 or ready==3,"Release check failed")
    end
    if ready == 0 and A.isfile(A.out .. "/release-version.txt") then
        local version = A.trim(A.read(A.out .. "/release-version.txt"))
        A.write(A.out .. "/release-trigger.properties", "version=" .. version .. "\r\n")
        print("trigger release version=" .. version)
    end
end

local function write_trigger(agent, issue, reason, comment)
    A.write(
        A.out .. "/trigger-" .. agent.id .. ".properties",
        "agent=" .. agent.id .. "\r\nissue=" .. tostring(issue)
            .. "\r\nreason=" .. reason .. "\r\njob=" .. tostring(agent.job) .. "\r\ncomment=" .. (comment or "") .. "\r\n")
    triggered[#triggered + 1] = tostring(agent.id)
    print("trigger agent=" .. agent.id .. " issue=" .. tostring(issue) .. " reason=" .. reason)
end

local function writer(agent)
    return A.ieq(agent.role, "author") or A.ieq(agent.role, "tester") or A.ieq(agent.role, "analyst")
end

local claimed = {}
local stampCache = {}

local function stamps_of(issueNumber, pullNumber)
    local key = tostring(issueNumber) .. ":" .. tostring(pullNumber)
    if stampCache[key] == nil then
        stampCache[key] = T.tail(issueNumber, pullNumber)
    end
    return stampCache[key]
end

local function trigger_from(agent, issueNumber, pullNumber)
    local stamps = stamps_of(issueNumber, pullNumber)
    if agent.id=="nikita" and stamps.waiting then
        local deploy=dofile(A.lib.."/deployment.lua")(A)
        local note=deploy.trigger(stamps,function(path)
            return dofile(A.lib.."/gitlab.lua")(A,"watch").api(path)
        end)
        if note then
            write_trigger(agent,issueNumber,"maintenance",note)
            return true
        end
    end
    if agent.id=="ruslan" and stamps.waiting then
        local iid
        for _,stamp in ipairs(stamps) do
            iid=tostring(stamp.body or ""):match("openintegrations%-env/%-/merge_requests/(%d+)") or iid
        end
        if iid then
            local ok,mr=pcall(function()
                return dofile(A.lib.."/gitlab.lua")(A,"watch").api("/merge_requests/"..iid)
            end)
            if ok and mr and mr.draft then
                write_trigger(agent,issueNumber,"review")
                return true
            end
        end
    end
    if not wake_any(agent, stamps, nil) then return false end
    local directive = admin.directive(stamps, agent)
    if admin.command(directive.body) then
        if agent.id ~= "nikita" or not admin.task(directive, os.time()) then return false end
        write_trigger(agent, issueNumber, "maintenance", directive.id)
        return true
    end
    if writer(agent) and claimed[tostring(issueNumber)] then
        print("agent=" .. agent.id .. " skips issue " .. tostring(issueNumber)
            .. ", another writer is already triggered")
        return false
    end
    if A.ieq(agent.role, "reviewer") and claimed[tostring(issueNumber)] then
        print("agent=" .. agent.id .. " waits for issue " .. tostring(issueNumber)
            .. ", a writer is already triggered")
        return false
    end
    if writer(agent) then claimed[tostring(issueNumber)] = true end
    local reason = A.ieq(agent.role, "reviewer") and "review" or "comments"
    write_trigger(agent, issueNumber, reason)
    return true
end

local function fresh_items()
    local rows,byIssue={},{}
    for _,mr in ipairs(G.open(true)) do
        local id=mr.headRefName:match("^alpaca/(%d+)$")
        if id and mr.baseRefName=="main" then byIssue[tonumber(id)]=mr.number end
    end
    for _,issue in ipairs(G.open(false)) do
        if not tostring(issue.body):find("<!-- release-state",1,true) then
            rows[#rows+1]={issue=issue.number,pull=byIssue[issue.number] or 0}
        end
    end
    return rows
end

local fresh = fresh_items()

for _, agent in ipairs(A.agents()) do
    local woke = false
    for _, item in ipairs(fresh) do
        if woke then break end
        if trigger_from(agent, item.issue, item.pull) then woke = true end
    end
    if not woke then print("agent=" .. agent.id .. " has no new mentions") end
end

if #triggered > 0 then
    A.write(A.out .. "/triggers.txt", table.concat(triggered, "\r\n") .. "\r\n")
end
os.exit(0)
