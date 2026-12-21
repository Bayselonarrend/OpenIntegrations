-- Nikita edits the stand in a sibling clone. Other agents do not receive this tree.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
if A.env("ALPACA_AGENT") ~= "nikita" then return end

local dest = A.abspath("../openintegrations-env")
local url,command=dofile(A.lib.."/env-git.lua")(A)
local branch = A.branch()

local function git(args, cwd)
    local cmd = command(cwd,unpack(args))
    local code = A.run(cmd)
    if code ~= 0 then os.exit(code) end
end

if not A.isdir(dest) then
    git({ "clone", "--branch", "main", url, dest })
else
    git({ "remote", "set-url", "origin", url }, dest)
    git({ "fetch", "origin", "main" }, dest)
end
local refs,status=A.capture(command(dest,"ls-remote","--heads",url,"refs/heads/"..branch))
assert(status==0,"Cannot check Env task branch")
local start="origin/main"
if A.trim(refs)~="" then
    git({"fetch",url,"refs/heads/"..branch},dest)
    start="FETCH_HEAD"
end
git({ "checkout", "-f", "-B", branch, start }, dest)
print("Checked out env " .. branch)
