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
    accepted="Изменения проверены и приняты. Слияние в основную ветку ещё не подтверждено.",
}
local text = results[target] or A.read(bodyFile)
if not text then A.die("Comment file not found: " .. bodyFile) end
local pr = A.trim(A.read(A.out.."/pr.txt") or "")
local hasMR = pr:match("^%d+$") ~= nil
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
if redacted > 0 then print("Removed Jenkins MCP token from the GitLab comment") end
if not text:find("<!-- alpaca -->", 1, true) then
    text = "<!-- alpaca -->\r\n\r\n" .. text
end
text = A.stamp_job(text)
text = A.brief(text)
if #text > 60000 then text = A.clip(text, 60000) .. "\r\n..." end
G.comment(target=="pr",id,text,target=="internal")
