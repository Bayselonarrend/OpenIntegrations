local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)

local bodyFile = arg[1]
local target = arg[2] or "pr"
local results = {
    passed="Выбранные тесты прошли.",
    failed="В выбранных тестах есть ошибки. Проверка не пройдена.",
    blocked="Не удалось запустить тесты. Результатов проверки нет.",
    build_failed="Сборка не прошла. Проверка изменений остановлена.",
    limit="Достигнут предел повторных попыток. Работа остановлена.",
}
local text = results[target] or A.read(bodyFile)
if not text then A.die("Comment file not found: " .. bodyFile) end
local stand=dofile(A.lib.."/stand.lua")(A)
local reviewing=stand.reviewing()
local pr = reviewing and (stand.id() or "") or A.trim(A.read(A.out.."/pr.txt") or "")
local hasMR = pr:match("^%d+$") ~= nil
if reviewing then G=stand.client() end
if results[target] then
    target="issue"
elseif target=="auto" then
    target=text==A.read(A.out.."/issue-reply.md") and "issue" or "discussion"
end
if target=="discussion" then target=hasMR and "pr" or "internal" end
if target~="pr" and target~="issue" and target~="internal" then A.die("Bad comment target: "..target) end
local id = target=="pr" and pr or A.issue()
local redacted
text, redacted = A.redact(text)
if redacted > 0 then print("Removed MCP token from the GitLab comment") end
if not text:find("<!-- alpaca -->", 1, true) then
    text = "<!-- alpaca -->\r\n\r\n" .. text
end
text = A.stamp_job(text)
text = A.brief(text)
if #text > 60000 then text = A.clip(text, 60000) .. "\r\n..." end
if arg[3] then
    assert(arg[3]:match("^[ime]%d+_%d+$") and arg[4]:match("^%d+$"),"Invalid queued comment key")
    local attempt=assert(A.trim(A.read(A.out.."/attempt.txt") or ""):match("^%d+$"),"Missing attempt")
    local key="<!-- alpaca-say: "..arg[3].." "..target.." "..arg[4].." attempt "..attempt.." -->"
    local login=A.agent(A.env("ALPACA_AGENT")).login
    for _,note in ipairs(G.notes(target=="pr",id)) do
        if note.author.login==login and note.body:find(key,1,true) then return end
    end
    text=text.."\n\n"..key
end
G.comment(target=="pr",id,text,target=="internal")
