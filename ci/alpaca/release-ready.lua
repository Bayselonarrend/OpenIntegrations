-- Mark a release pull request ready for review. Exit 2 when it is already ready.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)

local pr = A.trim(arg[1] or "")
if not pr:match("^%d+$") then A.die("Bad PR number: " .. pr) end
local view=G.view(true,pr,false)
if view.isDraft ~= true then os.exit(2) end
G.ready(pr)
