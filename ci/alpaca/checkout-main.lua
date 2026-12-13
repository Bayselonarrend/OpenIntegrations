local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local function git(args)
    local code = A.run(args)
    if code ~= 0 then os.exit(code) end
end

git({ "git", "fetch", "origin", "main" })
git({ "git", "checkout", "-f", "-B", "main", "origin/main" })
-- Pre-fetch history for the MCP git history methods, best effort. --depth
-- counts from the branch tips, so repeated runs stay idempotent; --deepen
-- counted from the current shallow boundary and grew the packs without bound.
A.clear_shallow_lock()
A.run({ "git", "fetch", "--depth=200", "--quiet", "origin" })
-- Pack maintenance: every fetch adds packs, and the Jenkins git plugin (JGit)
-- loads every pack index into the controller heap. Accumulated packs caused
-- OutOfMemoryError at checkout. gc --auto consolidates them once the pack
-- limit is reached; run it synchronously and prune unreachable objects.
A.run({ "git", "config", "gc.autoPackLimit", "8" })
A.run({ "git", "config", "gc.autoDetach", "false" })
A.run({ "git", "config", "gc.reflogExpire", "now" })
A.run({ "git", "config", "gc.reflogExpireUnreachable", "now" })
A.run({ "git", "gc", "--auto", "--prune=now", "--quiet" })
git({ "git", "clean", "-fd", "-e", "ci/alpaca/out", "-e", "/ci/alpaca/out" })
A.rmtree(A.out)
A.mkdirs(A.out)
print("Checked out main")
os.exit(0)
