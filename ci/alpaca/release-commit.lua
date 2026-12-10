-- Commit Ksenia's release edits on the current release branch and push them.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local branch = A.trim(A.env("ALPACA_BRANCH"))
if not branch:match("^release/%d+%.%d+%.%d+$") then
    A.die("Not a release branch: " .. branch)
end

A.run({ "git", "checkout", "HEAD", "--", "ci/alpaca" })

local code = A.run({ "lua", A.root .. "/release-files.lua" })
if code ~= 0 then os.exit(code) end

A.redact_changes()
A.run({ "git", "add", "-A" })
if A.isdir("ci/alpaca/out") then A.run({ "git", "reset", "-q", "--", "ci/alpaca/out" }) end
A.run({ "git", "reset", "-q", "--", "ci/alpaca" })

local quiet = A.run({ "git", "diff", "--cached", "--quiet" })
if quiet == 0 then
    print("NO_CHANGES")
    os.exit(2)
end
if quiet > 1 then os.exit(quiet) end

local msg = A.trim(A.read(A.out .. "/commit-msg.txt") or "")
if msg == "" then msg = "Релиз " .. branch:gsub("^release/", "") .. ": README" end
msg = A.trim((A.redact(msg)))
local file = A.out .. "/commit-msg.txt"
A.write(file, msg .. "\n")

local agent = A.agent("ksenia")
code = A.with_identity(agent, function()
    return A.run({ "git", "commit", "-F", file })
end)
if code ~= 0 then os.exit(code) end
code = A.run({ "git", "push", "origin", "HEAD:" .. branch })
if code ~= 0 then os.exit(code) end
print("PUSHED")
os.exit(0)
