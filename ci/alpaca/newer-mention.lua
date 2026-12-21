local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local T = dofile(A.lib .. "/targets.lua")(A)

local began = A.read(A.out .. "/began.txt")
if not began then A.die("began.txt is missing") end
began = A.timekey(began)

local prText = A.trim(A.read(A.out .. "/pr.txt") or "")
local pr = prText:match("^%d+$") and tonumber(prText) or 0
local function actionable(stamp)
    if arg[1]~="--handoff" then return A.mentions_agent(stamp.body) end
    for _,peer in ipairs(A.agents()) do
        if not A.ieq(peer.login,stamp.login) and A.reacts(peer,stamp.login) and A.mentioned(peer,stamp.body) then return true end
    end
    return false
end
for _, stamp in ipairs(T.stamps(tonumber(A.issue()), pr)) do
    if stamp.kind ~= "start"
        and A.timekey(stamp.at) > began
        and A.trusted(stamp.login)
        and actionable(stamp) then
        print("newer mention from " .. tostring(stamp.login))
        os.exit(0)
    end
end
os.exit(2)
