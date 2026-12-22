local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)

local C = dofile(A.lib .. "/changes.lua")(A)
local modes = {
    edit = true,
    ["translate-dict"] = true,
    ["explain-build"] = true,
    ["pick-tests"] = true,
    ["judge-tests"] = true,
    review = true,
    confirm = true,
    analyze = true,
    pipelines = true,
    release = true,
}
local mode = arg[1]
if not modes[mode] then A.die("Bad mode: " .. tostring(mode)) end

local issue = A.issue()
local prText = A.trim(A.read(A.out .. "/pr.txt") or "")
local agent = A.agent(A.env("ALPACA_AGENT"))

-- Mechanical modes do not need the issue feed: the dictionary session fills
-- empty keys, the test pick reads the changed files and the latest directive.
local minimal = (mode == "translate-dict" or mode == "pick-tests")

local function login_of(item)
    if type(item.author) == "table" and item.author ~= A.json.null and item.author.login then
        return tostring(item.author.login)
    end
    if type(item.user) == "table" and item.user ~= A.json.null and item.user.login then
        return tostring(item.user.login)
    end
    return "unknown"
end

local function peer(login)
    if type(agent.reactTo) ~= "table" then return false end
    for _, who in ipairs(agent.reactTo) do
        if not A.ieq(who, "bayselonarrend") and A.ieq(who, login) then return true end
    end
    return false
end

local function role_of(item, login)
    local body = type(item.body) == "string" and item.body or ""
    local marked = body:find("<!-- alpaca -->", 1, true) or body:find("<!-- alpaca-start -->", 1, true)
    if A.ieq(login, agent.login) and marked then return "alpaca" end
    if peer(login) then return "peer" end
    if A.ieq(login, "bayselonarrend") then return "owner" end
    return "context"
end

local function rows_of(items)
    local rows = {}
    if type(items) ~= "table" or items == A.json.null then return rows end
    for _, item in ipairs(items) do
        if type(item) == "table" and type(item.body) == "string" and item.body ~= "" then
            rows[#rows + 1] = item
        end
    end
    return rows
end

-- Job status comments ("Начинаю сборку", cycle markers) are noise for the next
-- session; substantive job comments and all human/peer comments stay.
local function status_noise(body)
    if body:find("alpaca-start", 1, true) or body:find("<!-- alpaca-attempt:",1,true) then return true end
    local cleaned = A.trim((body:gsub("<!%-%-.-%-%->", "")))
    if cleaned == "" then return true end
    return cleaned:find("^Начинаю сборку%.") ~= nil
        or cleaned:find("^Начинаю прогон тестов") ~= nil
        or cleaned:find("^Продолжаю сборку") ~= nil
        or cleaned:find("^Агент не менял код%.") ~= nil
        or cleaned:find("^Вижу комментарий") ~= nil
end

-- The newest comments carry the task; older history is cut to a character budget
-- so a long issue does not bloat every session prompt.
local history, owners, usedBodies = {}, {}, {}
local function append_thread(sb, heading, items, prop, budget)
    sb[#sb + 1] = "## " .. heading
    local rows = rows_of(items)
    if #rows == 0 then
        sb[#sb + 1] = "(none)"
        sb[#sb + 1] = ""
        return
    end
    table.sort(rows, function(a, b)
        return tostring(a[prop] or "") < tostring(b[prop] or "")
    end)
    for _, item in ipairs(rows) do
        local who = login_of(item)
        local entry = { author = who, role = role_of(item, who), at = item[prop], body = item.body, source = heading }
        history[#history + 1] = entry
        if entry.role == "owner" then owners[#owners + 1] = entry end
    end
    local picked = {}
    local used = 0
    local skipped = 0
    for i = #rows, 1, -1 do
        local item = rows[i]
        local who = login_of(item)
        if usedBodies[item.body] or (A.trusted(who) and role_of(item, who) ~= "owner" and status_noise(item.body)) then
            skipped = skipped + 1
        else
            local body = A.trim((item.body:gsub("<!%-%- alpaca%-job:.-%-%->", ""):gsub("<!%-%- alpaca%-handoff:.-%-%->", "")))
            local limit = role_of(item, who) == "owner" and math.max(4000, budget) or budget
            if #body > limit then body = A.clip(body, limit) .. "\n..." end
            if used + #body > budget and #picked > 0 then break end
            usedBodies[item.body] = true
            used = used + #body
            picked[#picked + 1] = { row = item, body = body }
        end
    end
    local omitted = #rows - #picked - skipped
    if omitted > 0 then
        sb[#sb + 1] = "(older comments omitted: " .. tostring(omitted) .. ")"
        sb[#sb + 1] = ""
    end
    for i = #picked, 1, -1 do
        local item = picked[i].row
        local who = login_of(item)
        sb[#sb + 1] = "### " .. who .. " (" .. role_of(item, who) .. ") " .. tostring(item[prop] or "")
        sb[#sb + 1] = picked[i].body
        sb[#sb + 1] = ""
    end
end

local promptPath = A.root .. "/prompts/" .. mode .. ".md"
local agentPrompt = A.root .. "/agents/" .. agent.id .. "/prompt.md"
if not A.isfile(promptPath) then A.die("Prompt not found: " .. promptPath) end
if not A.isfile(agentPrompt) then A.die("Prompt not found: " .. agentPrompt) end

local issueObj = nil
local prObj = nil
if not minimal then
    issueObj=G.view(false,issue,true)
    if prText:match("^%d+$") then prObj=G.view(true,prText,true) end
end
local directive = A.decode(A.read(A.out .. "/directive.json") or "{}", "directive")
local stand=dofile(A.lib.."/stand.lua")(A)
local envMR=A.trim(A.read(A.out.."/env-mr.txt") or "")
local envObj
if envMR:match("^%d+$") and (agent.id=="ruslan" or agent.id=="ksenia" or agent.id=="nikita")
    and A.env("GITLAB_CI")=="true" then
    envObj=stand.client().view(true,envMR,true)
    stand.choose(directive, prText:match("^%d+$") and prText or nil)
end
local refs = {}
local triage=issueObj and issueObj.confidential and issueObj.body:find("<!-- opi-triage ",1,true)
local recovery=mode=="pipelines" and directive.nativeIssue and directive.internal
    and directive.body:match("^<!%-%- alpaca%-stop: [ime]%d+_%d+ nikita %-%->")
A.atomic(A.out.."/triage.txt",(triage or recovery) and "team" or "")
A.atomic(A.out.."/failure-triage.txt",triage and "yes" or "")
if not minimal and A.env("GITLAB_CI")=="true" then
    refs=dofile(A.lib.."/gitlab-reports.lua")(A,G,directive,prObj,issueObj,mode~="maintenance")
end
A.atomic(A.out .. "/report-refs.txt", table.concat(refs, "\n"))
local sb = {}
local function sb_bytes()
    local total = 0
    for _, line in ipairs(sb) do total = total + #line + 1 end
    return total
end
-- The mode comes first. Behind the rules block a session took the pick-tests task
-- for a code edit and rewrote the module before it reached test_job (AlpacaWork #129).
sb[#sb + 1] = "# Режим сессии: " .. mode
sb[#sb + 1] = ""
local modePrompt = A.trim(A.read(promptPath) or "")
sb[#sb + 1] = modePrompt
if mode=="edit" or mode=="confirm" or mode=="pipelines" or mode=="analyze" or mode=="review" then
    sb[#sb+1]="Решение о слиянии любого MR принимает владелец. Если поручение без MR полностью выполнено и следующего исполнителя нет, заверши его через say с completed=true. Если требуется действие владельца, используй wait_for_human. Для передачи результата используй MCP handoff(next_agent, text) без @упоминаний. Выбери одного коллегу по id nikita, polina, vitaly, ruslan или ksenia. Ты уполномочен сохранить поручение локально. Воркер проверит адресата и опубликует поручение от имени агента в MR или внутренней заметке. Уведомление о готовности MR публикует оркестратор."
end
if triage and prObj and (mode=="confirm" or mode=="review" or mode=="analyze") then
    local R=dofile(A.lib.."/report-review.lua")(A)
    local rows=assert(C.read())
    if R.required(rows) then
        local sha,status=A.capture({"git","rev-parse","HEAD"})
        sha=A.trim(sha)
        assert(status==0 and sha==prObj.headRefOid,"MR changed before diagnostic replay")
        local ok,passed,details=pcall(R.check,G,issueObj,sha,rows)
        local result={sha=sha,passed=ok and passed or false,details=details or ""}
        A.atomic(A.out.."/report-check.json",A.json.encode(result))
        sb[#sb+1]="Проверка диагностики на текущем SHA. Изолированный повтор на обезличенных фрагментах исходных журналов: "
            ..(result.passed and "совпало" or "не подтверждено")..". Контрольные значения получи через gitlab_report по каждому номеру из описания задачи."
        sb[#sb+1]="Самостоятельно сравни diff с каждым исходным заданием через gitlab_report(ref,text=#номер). MCP работает из main, результат версии MR дан выше. Проверь соответствие методу и отсутствие утечек. Не опирайся на чужой вердикт или только на фикстуры. В выводе перечисли номера заданий с #, состояния и коды. Если повтор не подтверждён или есть дефект, верни через handoff с next_agent=nikita. Полина при успехе выбирает handoff с next_agent=ruslan и test_job=none, не меняет файлы. Ксения в выводе отдельно указывает «Исходная цель» и «Осталось», сверяет задачу с доказательствами и отличает восстановление диагностики от устранения падения."
    end
end
if triage and (mode=="confirm" or mode=="pipelines") then
    sb[#sb+1]="В задаче opi-triage оставь исполнителя следующего шага. Передай подтверждённое исправление одному коллеге через handoff. Если Полине не хватает данных, запроси у Никиты конкретную диагностику без предположений о виновнике. Если Никита уже проверил это или нужны действия владельца, вызови wait_for_human с конкретным вопросом. При подтверждённом устранении сбоя сообщи владельцу, как проверен результат и можно ли закрыть задачу."
end
if mode=="pipelines" then
    sb[#sb+1]="Если подготовил изменение стенда для упавшего теста, укажи в handoff исполнителя повторной проверки (next_agent=vitaly или polina) и конкретный тест. Задание отправит черновик Env MR на ревью Руслану и сохранит исполнителя до слияния. Владельца зови только после ready to merge. Не вызывай wait_for_human вместо публикации изменённых файлов."
end
if recovery then
    sb[#sb+1]="Оркестратор передал сбой запуска агента или дочерней проверки. Сначала проверь указанные задания через gitlab_report и актуальное состояние инфраструктуры. Не выполняй исходную работу коллеги. Только после подтверждения восстановления вызови автора поручения один раз через handoff, укажи исходную задачу. Если требуется участие владельца, вызови wait_for_human. Не запрашивай /admin от имени агента."
end
if mode=="edit" or mode=="confirm" or mode=="review" or mode=="analyze" or mode=="pipelines" then
    sb[#sb+1]="Если подтверждено, что продолжение требует действия владельца (например, повторный вход по QR в GreenAPI или GreenMax), вызови только wait_for_human до правок. Кратко укажи доказательство и действие. Не проси присылать код, QR или секреты. Одного падения теста недостаточно. Пауза заменяет say, передачу коллегам и проверки. После вызова заверши сессию."
    if directive.resume then
        sb[#sb+1]="Владелец сообщил о выполнении запроса. Проверь устранение причины из последней заметки ожидания и продолжи исходное поручение. Старое падение не доказывает, что проблема осталась."
    end
end
if mode=="edit" or mode=="confirm" or mode=="analyze" or mode=="pipelines" then
    sb[#sb + 1] = "Ответ пользователю и итог работы отправляй через say с audience=user. Они видны в Issue и могут попасть на GitHub. Не включай логи, внутренние ссылки и поручения агентам. Для технической заметки без передачи используй audience=team. Для передачи достаточно одного handoff. Метод answer всегда отвечает в Issue."
end
sb[#sb + 1] = ""
local skill = not minimal and A.read(A.norm(A.root .. "/../../.agents/skills/alpaca/SKILL.md")) or ""
if mode=="pipelines" and not minimal then
    -- Match the editing instructions to the tooling overlay on older issue branches.
    local current,status=A.capture({"git","show","origin/main:.agents/skills/alpaca/SKILL.md"})
    assert(status==0,"Cannot read main Alpaca skill")
    skill=current
end
if skill:sub(1, 3) == "---" then
    local close = skill:find("\n---", 4, true)
    if close then
        local lineEnd = skill:find("\n", close + 4, true)
        if lineEnd then skill = skill:sub(lineEnd + 1) end
    end
end
if not minimal then
    sb[#sb + 1] = A.trim(skill)
    if mode == "judge-tests" or mode == "explain-build" or mode == "release" then
        sb[#sb + 1] = "Agent: " .. agent.id .. " (" .. agent.name .. ")"
    else
        sb[#sb + 1] = A.trim(A.read(agentPrompt) or "")
    end
end
sb[#sb + 1] = "Reason: " .. A.env("ALPACA_REASON")
sb[#sb + 1] = "Cycle: " .. (A.read(A.out.."/attempt.txt") or A.env("ALPACA_CYCLE")) .. " of " .. A.env("ALPACA_MAX")
sb[#sb + 1] = "Branch: " .. A.env("ALPACA_BRANCH")
if mode == "edit" or mode == "confirm" then
    sb[#sb + 1] = "MR: " .. (prObj and ("!" .. prText) or "none")
end
if #refs > 0 then sb[#sb + 1] = "MCP gitlab_report: " .. table.concat(refs, ", ") end
sb[#sb + 1] = ""
local prompts_bytes = sb_bytes()
if not minimal then
    sb[#sb + 1] = "## Issue " .. tostring(issueObj.number)
    sb[#sb + 1] = "### " .. tostring(issueObj.title or "")
    sb[#sb + 1] = ""
    if type(issueObj.body) == "string" and issueObj.body ~= "" then
        sb[#sb + 1] = A.clip(A.trim(issueObj.body), 6000)
    end
    sb[#sb + 1] = ""
    local budget = (mode == "judge-tests" or mode == "explain-build" or mode == "release") and 1500 or 2400
    append_thread(sb, "Issue comments", issueObj.comments, "createdAt", budget)
    if prObj then
        append_thread(sb, "MR comments", prObj.comments, "createdAt", budget)
        append_thread(sb, "MR reviews", prObj.reviews, "submittedAt", 2200)
    end
    if envObj then
        sb[#sb + 1] = "## Env MR !" .. envMR .. (envObj.isDraft and " (черновик)" or " (ready to merge)")
        sb[#sb + 1] = "SHA " .. tostring(envObj.headRefOid or "")
        sb[#sb + 1] = ""
        append_thread(sb, "Env MR comments", envObj.comments, "createdAt", budget)
        append_thread(sb, "Env MR reviews", envObj.reviews, "submittedAt", 2200)
    end
    table.sort(owners, function(a,b) return a.at > b.at end)
    if owners[1] and not usedBodies[owners[1].body] then
        usedBodies[owners[1].body] = true
        sb[#sb + 1] = "## Latest owner comment\n" .. A.clip(owners[1].body, 4000)
    end
end
if mode ~= "translate-dict" and directive.body and not usedBodies[directive.body] then
    sb[#sb + 1] = "## Trigger from " .. directive.login .. "\n" .. A.clip((directive.body:gsub("<!%-%- alpaca%-handoff:.-%-%->", "")), 4000)
end
local threads_bytes = sb_bytes()
local V = dofile(A.lib .. "/verification.lua")(A)
local verification = V.context(issueObj, history, directive)
if mode == "edit" or mode == "confirm" then
    A.atomic(A.out .. "/verification.txt", verification.platform .. " " .. V.before_review(verification))
end
if not minimal and (verification.previous or verification.platform ~= "none") then
    sb[#sb+1] = "## Verification (task_context: verification)\n" .. A.json.encode(verification)
end
if mode ~= "translate-dict" then
    local rows, base = C.read()
    local head = A.trim((A.capture({ "git", "rev-parse", "HEAD" })))
    local methods = C.methods(rows, base)
    local state = { verification = verification, methods = A.json.array(methods), issue = issue, head = head, base = base, directive = directive,
        changes = A.json.array(rows or {}), history = A.json.array(history), body = issueObj and issueObj.body or "" }
    A.atomic(A.out .. "/context.json", A.json.encode(state))
    sb[#sb + 1] = "## Branch changes from " .. (base or "unknown") .. " to " .. head
    sb[#sb + 1] = rows and C.summary(rows) or "Diff unavailable, inspect git history."
    if envObj then
        local dest=A.abspath("../openintegrations-env")
        local envDiff=A.capture({"git","-C",dest,"diff","--stat","origin/main...HEAD"})
        sb[#sb + 1] = "## Env changes from origin/main to HEAD"
        sb[#sb + 1] = envDiff ~= "" and envDiff or "Diff unavailable, inspect ../openintegrations-env."
    end
    if #methods > 0 then sb[#sb + 1] = "BSL (partial): " .. A.clip(table.concat(methods, ", "), 1200) end
end
local diff_bytes = sb_bytes()

if mode == "translate-dict" then
    local dict = A.decode(A.read("service/dictionaries/en.json"), "en.json")
    local empty = {}
    for key, value in pairs(dict) do
        if type(value) == "string" and A.trim(value) == "" then empty[#empty + 1] = key end
    end
    table.sort(empty)
    sb[#sb + 1] = ""
    sb[#sb + 1] = "## Empty dictionary keys"
    if #empty == 0 then
        sb[#sb + 1] = "(none)"
    else
        local shown = #empty
        if shown > 400 then shown = 400 end
        for i = 1, shown do sb[#sb + 1] = empty[i] end
        if #empty > 400 then sb[#sb + 1] = "..." end
    end
end

if mode == "confirm" then
    local pending = A.capture({ "git", "status", "--porcelain" })
    local diff = A.capture({ "git", "diff", "HEAD", "--", "src/ru/BSL/OpenIntegrations" })
    sb[#sb + 1] = ""
    sb[#sb + 1] = "## Uncommitted changes"
    sb[#sb + 1] = A.clip(A.limit(pending, 100), 2000)
    sb[#sb + 1] = "## Uncommitted public BSL diff"
    sb[#sb + 1] = A.clip(A.limit(diff, 200), 8000)
end

if mode == "explain-build" then
    local log = A.read(A.out .. "/build-log.txt")
    sb[#sb + 1] = ""
    sb[#sb + 1] = "BigFloppa result: " .. A.env("DOWNSTREAM_RESULT")
    sb[#sb + 1] = "BigFloppa url: " .. A.env("DOWNSTREAM_URL")
    sb[#sb + 1] = "## Build log"
    sb[#sb + 1] = A.redact(C.log(log or "log unavailable"))
end

if mode == "judge-tests" or mode == "release" then
    local summary = A.read(A.out .. "/tests-summary.md")
    sb[#sb + 1] = ""
    sb[#sb + 1] = "## Test results"
    sb[#sb + 1] = A.redact(C.log(summary or "summary unavailable"))
end

if mode == "release" then
    local step = A.read(A.out .. "/release-step.md")
    local state = A.read(A.out .. "/release-state.json")
    local latest = A.capture({ "git", "log", "-1", "--format=%H %s" })
    local latestStat = A.capture({ "git", "diff", "--stat", "HEAD^", "HEAD" })
    sb[#sb + 1] = ""
    sb[#sb + 1] = "## Current release step"
    sb[#sb + 1] = step or "step unavailable"
    sb[#sb + 1] = "## Release state"
    sb[#sb + 1] = state or "state unavailable"
    sb[#sb + 1] = "## Latest commit"
    sb[#sb + 1] = latest
    sb[#sb + 1] = A.clip(A.limit(latestStat, 60), 3000)
end

if A.env("GITLAB_CI")=="true" and not minimal then
    local attempt=tonumber(A.read(A.out.."/attempt.txt")) or 1
    if attempt>1 then
        sb[#sb+1]="Повтор после прерывания или сбоя CI. Сначала проверь сохранённые изменения и gitlab_report. Исправь причину сбоя без дублирования прошлых действий. Если изменений больше не нужно, но проверка не завершилась, явно запроси её через request_tests (Виталий) или test_job (Полина)."
    end
end
local task = table.concat(sb, "\n") .. "\n"
A.write(A.out .. "/task.md", task)
print("Wrote task.md for " .. mode .. " (" .. #task .. " bytes; prompts=" .. prompts_bytes
    .. ", threads=" .. (threads_bytes - prompts_bytes)
    .. ", diff=" .. (diff_bytes - threads_bytes)
    .. ", extras=" .. (#task - diff_bytes) .. ")")
os.exit(0)
