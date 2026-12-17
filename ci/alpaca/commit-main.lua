local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local function git_exit(args)
    local code = A.run(args)
    if code ~= 0 then os.exit(code) end
end

local head, headCode = A.capture({ "git", "rev-parse", "--abbrev-ref", "HEAD" })
if headCode ~= 0 or A.trim(head) ~= "main" then
    A.die("Refusing to push: HEAD is " .. A.trim(head))
end

A.redact_changes()
git_exit({ "git", "add", "--", "ci" })
if A.isdir("service") then git_exit({ "git", "add", "--", "service" }) end
if A.isdir(".agents") then git_exit({ "git", "add", "--", ".agents" }) end
if A.isfile("AGENTS.md") then git_exit({ "git", "add", "--", "AGENTS.md" }) end
if A.isdir("ci/alpaca/out") then A.run({ "git", "reset", "-q", "--", "ci/alpaca/out" }) end

local staged, stagedCode = A.capture({ "git", "diff", "--cached", "--name-only" })
if stagedCode ~= 0 then os.exit(stagedCode) end
for _, path in ipairs(A.lines(staged)) do
    local norm = A.trim(path):gsub("\\", "/")
    if (norm:match("^ci/") and not A.is_feelings(norm)) or norm:match("^%.agents/skills/")
        or norm == "AGENTS.md" or norm == "service/release-checklist.json" then
        A.die("Requires review: " .. norm)
    end
    if norm ~= "" and not A.nikita_path(norm) then
        A.die("Refusing to commit " .. norm)
    end
end

local quiet = A.run({ "git", "diff", "--cached", "--quiet" })
if quiet == 0 then
    print("NO_CHANGES")
    os.exit(2)
end
if quiet > 1 then os.exit(quiet) end

local msgFile = A.out .. "/commit-msg.txt"
local msg = A.trim(A.read(msgFile) or "")
if #msg > 4000 then msg = A.trim(A.clip(msg, 4000)) end
if msg == "" then msg = "Правка пайплайна" end
local redacted
msg, redacted = A.redact(msg)
if redacted > 0 then print("Removed Jenkins MCP token from the commit message") end
A.write(msgFile, msg .. "\n")

local agent = A.agent(A.env("ALPACA_AGENT"))
local code = A.with_identity(agent, function()
    return A.run({ "git", "commit", "-F", msgFile })
end)
if code ~= 0 then os.exit(code) end
local pushCode = A.run({ "git", "push", "origin", "HEAD:main" })
if pushCode ~= 0 then
    -- main can move while the agent session runs; rebase onto it and retry.
    git_exit({ "git", "fetch", "origin", "main" })
    git_exit({ "git", "rebase", "origin/main" })
    git_exit({ "git", "push", "origin", "HEAD:main" })
end
print("PUSHED")
os.exit(0)
