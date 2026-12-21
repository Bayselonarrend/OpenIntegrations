local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)

local lookup = false
for i = 1, #arg do
    if arg[i] == "--lookup" then lookup = true end
end

local issue = A.issue()
local branch = A.branch()
A.mkdirs(A.out)

local function open_pr()
    for _,mr in ipairs(G.open(true)) do
        if mr.headRefName==branch and mr.baseRefName=="main" then return tostring(mr.number) end
    end
end

if not lookup then
    local code = A.run({ "git", "push", "origin", "HEAD:" .. branch })
    if code ~= 0 then os.exit(code) end
end

local pr=open_pr()
if not pr and not lookup then
    local agent=A.agent(A.env("ALPACA_AGENT"))
    local title=G.view(false,issue).title
    local body="Alpaca-Issue: "..issue.."\n\nRefs #"..issue
    pr=tostring(G.create(branch,title,body,agent.reviewers or {agent.reviewer}))
end
A.write(A.out.."/pr.txt",pr or "pending")
local envMR
local agent=A.env("ALPACA_AGENT")
if agent=="nikita" or agent=="ruslan" or agent=="ksenia" then
    envMR=dofile(A.lib.."/stand.lua")(A).lookup()
end
print("MR "..(pr or "pending")..(envMR and (" Env !"..envMR) or ""))
