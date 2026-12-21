local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local stand = dofile(A.lib .. "/stand.lua")(A)
local reviewing = stand.reviewing()
local G = reviewing and stand.client() or dofile(A.lib .. "/gitlab.lua")(A)
local T = dofile(A.lib .. "/targets.lua")(A)

local agent = A.agent(A.env("ALPACA_AGENT"))
local reviewer = tostring(agent.reviewer or "")
if reviewer == "" then os.exit(2) end
if not A.ieq(A.env("ALPACA_REASON"), "comments") then os.exit(2) end
local pr = reviewing and (stand.id() or "") or A.trim(A.read(A.out .. "/pr.txt") or "")
if not pr:match("^%d+$") then os.exit(2) end

local view=G.view(true,pr,true)
if view.state~="OPEN" then os.exit(2) end

local latest = nil
if type(view.reviews) == "table" then
    for _, review in ipairs(view.reviews) do
        if type(review) == "table" and type(review.author) == "table" and A.ieq(review.author.login, reviewer) then
            if not latest or tostring(review.submittedAt or "") > tostring(latest.submittedAt or "") then
                latest = review
            end
        end
    end
end
if not latest or not A.ieq(latest.state, "APPROVED") then os.exit(2) end

local approvedAt = A.timekey(latest.submittedAt)
local stamps = reviewing and T.stamps(tonumber(A.issue()), 0) or T.stamps(tonumber(A.issue()), tonumber(pr))
if reviewing then
    for _, note in ipairs(G.notes(true, pr)) do
        if G.trusted(note.user, note.body) then
            stamps[#stamps + 1] = {login=note.user.username, at=note.created_at, kind="job", body=note.body}
        end
    end
end
for _, stamp in ipairs(stamps) do
    if stamp.kind ~= "start"
        and not A.ieq(stamp.login, agent.login)
        and A.reacts(agent, stamp.login)
        and A.timekey(stamp.at) > approvedAt then
        print("newer comment after approval, draft stays")
        os.exit(2)
    end
end

if not view.isDraft then os.exit(0) end
G.ready(pr)
local body = A.out .. "/comment.md"
A.write(body, A.stamp_job("<!-- alpaca -->\r\n\r\n" .. reviewer .. " одобрил изменения. Снимаю черновик, MR готов.\r\n"))
G.comment(true,pr,A.read(body))
