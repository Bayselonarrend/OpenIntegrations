-- Mark a release pull request ready for review. Exit 2 when it is already ready.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local pr = A.trim(arg[1] or "")
if not pr:match("^%d+$") then A.die("Bad PR number: " .. pr) end
local view = A.json_out({
    "gh", "pr", "view", pr, "--repo", A.repo, "--json", "isDraft",
}, "gh pr view")
if view.isDraft ~= true then os.exit(2) end
os.exit(A.run({ "gh", "pr", "ready", pr, "--repo", A.repo }))
