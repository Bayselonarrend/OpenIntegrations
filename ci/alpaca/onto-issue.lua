-- Put the current uncommitted tree on alpaca/<issue>. Does not clean or reset.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local branch = A.branch()

local function git(args)
    local code = A.run(args)
    if code ~= 0 then os.exit(code) end
end

git({ "git", "fetch", "origin", "main" })
local remote, remoteCode = A.capture({ "git", "ls-remote", "--heads", "origin", branch })
if remoteCode ~= 0 then os.exit(remoteCode) end
if A.trim(remote) ~= "" then
    git({ "git", "fetch", "origin", branch })
    git({ "git", "checkout", "-B", branch, "origin/" .. branch })
else
    git({ "git", "checkout", "-B", branch, "origin/main" })
end
print("On " .. branch)
os.exit(0)
