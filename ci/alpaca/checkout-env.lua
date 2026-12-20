-- Nikita edits the stand in a sibling clone. Other agents do not receive this tree.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
if A.env("ALPACA_AGENT") ~= "nikita" then return end

local dest = A.abspath("../openintegrations-env")
local token = A.env("CI_JOB_TOKEN")
local url = "http://127.0.0.1:8929/main/openintegrations-env.git"
if token ~= "" then
    url = "http://gitlab-ci-token:" .. token .. "@127.0.0.1:8929/main/openintegrations-env.git"
end
local branch = A.branch()

local function git(args, cwd)
    local cmd = { "git" }
    if cwd then
        cmd[#cmd + 1] = "-C"
        cmd[#cmd + 1] = cwd
    end
    for _, arg in ipairs(args) do cmd[#cmd + 1] = arg end
    local code = A.run(cmd)
    if code ~= 0 then os.exit(code) end
end

if not A.isdir(dest) then
    git({ "clone", "--branch", "main", url, dest })
else
    git({ "remote", "set-url", "origin", url }, dest)
    git({ "fetch", "origin", "main" }, dest)
end
git({ "checkout", "-f", "-B", branch, "origin/main" }, dest)
print("Checked out env " .. branch)
