-- After open_pr, make sure the queued comment mentions the agent reviewer.
-- Review requests alone do not wake Ruslan: watcher looks for @login.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local agent = A.agent(A.env("ALPACA_AGENT"))
local reviewer = tostring(agent.reviewer or "")
if reviewer == "" and type(agent.reviewers) == "table" then
    for _, login in ipairs(agent.reviewers) do
        login = tostring(login or "")
        if login ~= "" and not A.ieq(login, "bayselonarrend") then
            reviewer = login
            break
        end
    end
end
if reviewer == "" then
    print("no reviewer")
    os.exit(0)
end

local mention = "@" .. reviewer
local path = A.out .. "/comment.md"
local text = A.read(path)
if not text or A.trim(text) == "" then
    local marker = A.isfile(A.out .. "/started.txt") and "" or "<!-- alpaca-start -->\n\n"
    text = "<!-- alpaca -->\n" .. marker .. "Черновик PR открыт.\n\n" .. mention .. "\n"
elseif not text:find(mention, 1, true) then
    if text:sub(-1) ~= "\n" then text = text .. "\n" end
    text = text .. "\n" .. mention .. "\n"
else
    print("reviewer already mentioned")
    os.exit(0)
end

A.write(path, text)
print("mentioned " .. reviewer)
os.exit(0)
