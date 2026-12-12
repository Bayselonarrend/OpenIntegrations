local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local function git(args)
    local code = A.run(args)
    if code ~= 0 then os.exit(code) end
end

git({ "git", "fetch", "origin", "main" })
git({ "git", "checkout", "-f", "-B", "main", "origin/main" })
-- Pre-deepen for the MCP git history methods, best effort.
A.clear_shallow_lock()
A.run({ "git", "fetch", "--deepen=200", "--quiet", "origin" })
git({ "git", "clean", "-fd", "-e", "ci/alpaca/out", "-e", "/ci/alpaca/out" })
A.rmtree(A.out)
A.mkdirs(A.out)
print("Checked out main")
os.exit(0)
