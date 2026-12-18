local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)

local issue = A.issue()
local state=G.view(false,issue).state
if not A.ieq(state, "OPEN") then
    print("issue " .. issue .. " is " .. state)
    os.exit(3)
end
print("issue " .. issue .. " is open")
os.exit(0)
