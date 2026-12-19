local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local T = dofile(A.lib .. "/targets.lua")(A)

local agent = A.agent(A.env("ALPACA_AGENT"))
local issue = A.issue()
local pr = 0
local prText = A.trim(A.read(A.out .. "/pr.txt") or "")
if prText:match("^%d+$") then pr = tonumber(prText) end

local stamps = T.stamps(tonumber(issue), pr)
local latest = A.latest_start(agent, stamps)
local directive = A.latest_directive(stamps, agent)
if directive and dofile(A.lib .. "/maintenance.lua")(A).command(directive.body) then os.exit(2) end
local seen = {}
local count = 0
for _, stamp in ipairs(stamps) do
    if A.wakes(agent, stamp, latest, directive) and stamp.id ~= "" and not seen[stamp.id] then
        seen[stamp.id] = true
        if A.env("GITLAB_CI")=="true" then
            -- A reaction is a durable acknowledgement. Leave interrupted work eligible.
            local G=dofile(A.lib.."/gitlab.lua")(A)
            local marker="<!-- alpaca-attempt: "..stamp.id.." -->"
            local attempts=0
            for _,row in ipairs(stamps) do
                if row.login==agent.login and row.body:find(marker,1,true) then attempts=attempts+1 end
            end
            if attempts>=3 or (not A.ieq(stamp.login,"bayselonarrend") and A.hops(stamps)>=16) then
                G.comment(false,issue,"<!-- alpaca -->\nЛимит попыток исчерпан. @bayselonarrend, проверь задание и вызови меня повторно.",true)
                T.eyes(stamp.id)
                os.exit(2)
            end
            G.comment(false,issue,marker.."\n"..agent.login.." · GitLab job #"..A.env("CI_JOB_ID").." · попытка "..(attempts+1),true)
            A.write(A.out.."/attempt.txt",tostring(attempts+1))
        else
            T.eyes(stamp.id)
        end
        print("Claim " .. stamp.id)
        count = count + 1
    end
end
if count == 0 then os.exit(2) end
if directive and not A.ieq(directive.login, "bayselonarrend") and A.hops(stamps) >= 16 then
    local file = A.out .. "/comment.md"
    A.write(file, "<!-- alpaca -->\n\nДостигнут предел 16 запусков по обращениям агентов. "
        .. "@bayselonarrend, для продолжения упомяни нужного агента в новом комментарии.\n")
    if A.run({ "lua", A.root .. "/comment-pr.lua", file, "discussion" }) ~= 0 then os.exit(1) end
    os.exit(2)
end
A.atomic(A.out .. "/directive.json", A.json.encode(directive))
os.exit(0)
