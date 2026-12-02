local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local head, headCode = A.capture({ "git", "rev-parse", "--abbrev-ref", "HEAD" })
head = A.trim(head or "")
if headCode ~= 0 then os.exit(headCode) end

local target
if head == "main" then
    target = "main"
else
    local issue = A.env("ALPACA_ISSUE")
    local branch = A.env("ALPACA_BRANCH")
    if issue:match("^%d+$") and branch == "alpaca/" .. issue and head == branch then
        target = branch
    else
        print("SKIP")
        os.exit(2)
    end
end

if not A.isdir(".agents/notes") then
    print("NO_CHANGES")
    os.exit(2)
end

A.redact_changes()
local added = A.run({ "git", "add", "--", ".agents/notes" })
if added ~= 0 then os.exit(added) end

local staged, stagedCode = A.capture({ "git", "diff", "--cached", "--name-only" })
if stagedCode ~= 0 then os.exit(stagedCode) end
local keep = false
for _, path in ipairs(A.lines(staged)) do
    local norm = A.trim(path):gsub("\\", "/")
    if norm ~= "" then
        if A.is_notes(norm) then
            keep = true
        else
            local code = A.run({ "git", "reset", "-q", "--", path })
            if code ~= 0 then os.exit(code) end
        end
    end
end
if not keep then
    print("NO_CHANGES")
    os.exit(2)
end

A.mkdirs(A.out)
local msgFile = A.out .. "/notes-msg.txt"
A.write(msgFile, "Заметка агента\n")

local agent = A.agent(A.env("ALPACA_AGENT"))
local code = A.with_identity(agent, function()
    return A.run({ "git", "commit", "-F", msgFile })
end)
if code ~= 0 then os.exit(code) end
local pushed = A.run({ "git", "push", "origin", "HEAD:" .. target })
if pushed ~= 0 then os.exit(pushed) end
print("PUSHED")
os.exit(0)
