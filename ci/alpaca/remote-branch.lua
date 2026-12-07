-- Exit 0 when ALPACA_BRANCH is on origin, 2 when the issue branch was never pushed.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local branch = A.branch()
local remote, code = A.capture({ "git", "ls-remote", "--heads", "origin", branch })
if code ~= 0 then os.exit(code) end
if A.trim(remote) == "" then
    print("MISSING")
    os.exit(2)
end
print("PRESENT")
os.exit(0)
