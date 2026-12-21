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
            local attempts=dofile(A.lib.."/attempts.lua")(A,G)
            local previous,escalated,stopped=attempts.history(stamps,agent,stamp.id)
            if stopped then
                T.eyes(stamp.id)
                os.exit(2)
            end
            if stamp.resume then marker=marker.."\n<!-- alpaca-resume: "..stamp.resume.." -->" end
            if stamp.deployment then
                assert(agent.id=="nikita" and stamp.resume and stamp.ownerId==1)
                local env=dofile(A.lib.."/gitlab.lua")(A,true)
                dofile(A.lib.."/human.lua")(A).release(G,env,issue,agent,stamp,marker)
                T.eyes(stamp.id)
                os.exit(2)
            end
            local hops=not A.ieq(stamp.login,"bayselonarrend") and A.hops(stamps)>=16
            local message,stop=attempts.message(agent,marker,previous,hops,escalated)
            if stop then
                dofile(A.lib.."/human.lua")(A).stop(G,issue,agent,message)
                T.eyes(stamp.id)
                os.exit(2)
            end
            G.comment(false,issue,message,true)
            if stamp.resume then dofile(A.lib.."/human.lua")(A).label(G,issue,false) end
            A.write(A.out.."/attempt.txt",tostring(#previous+1))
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
-- A diagnostic handoff is useful once per owner request. Keep the full
-- history here, before prepare-task clips the conversation for the model.
directive.hops=A.hops(stamps)
for _,row in ipairs(stamps) do
    if A.ieq(row.login,"bayselonarrend") and A.mentions_agent(row.body) then
        directive.nikitaSeen=nil
    elseif A.ieq(row.login,"NikitaTheAlpaca") and row.kind=="job" then
        directive.nikitaSeen=true
    end
end
A.atomic(A.out .. "/directive.json", A.json.encode(directive))
os.exit(0)
