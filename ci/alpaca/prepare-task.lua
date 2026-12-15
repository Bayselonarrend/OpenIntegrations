local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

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
    if marked then return "alpaca" end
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
    if body:find("alpaca-start", 1, true) then return true end
    local cleaned = A.trim((body:gsub("<!%-%-.-%-%->", "")))
    if cleaned == "" then return true end
    return cleaned:find("^Начинаю сборку%.") ~= nil
        or cleaned:find("^Начинаю прогон тестов") ~= nil
        or cleaned:find("^Продолжаю сборку") ~= nil
        or cleaned:find("^Агент не менял код%.") ~= nil
        or cleaned:find("^Вижу комментарий") ~= nil
end

-- Key lines of a test log for the session; the full log stays in Jenkins and in
-- tests-summary.md, the agent reads the file when it needs more.
local function brief_log(text)
    text = tostring(text or "")
    local rows = A.lines(text)
    if #rows <= 120 then return text end
    local kept = {}
    for _, row in ipairs(rows) do
        if row:find("OPITest/", 1, true) or row == "---"
            or row:find("ERROR in test ", 1, true)
            or row:find("Timeout has been exceeded", 1, true)
            or row:find("Setting overall build result", 1, true)
            or row:find("Finished:", 1, true)
            or row:find("did not start", 1, true)
            or row:find("invalid:", 1, true) then
            kept[#kept + 1] = row
            if #kept >= 120 then break end
        end
    end
    if #kept == 0 then return A.tail(text, 60) end
    return table.concat(kept, "\n") .. "\n..."
end

-- The newest comments carry the task; older history is cut to a character budget
-- so a long issue does not bloat every session prompt.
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
    local picked = {}
    local used = 0
    local skipped = 0
    for i = #rows, 1, -1 do
        local item = rows[i]
        local who = login_of(item)
        if role_of(item, who) == "alpaca" and status_noise(item.body) then
            skipped = skipped + 1
        else
            local body = A.trim(item.body)
            if #body > 6000 then body = A.clip(body, 6000) .. "\n..." end
            if used + #body > budget and #picked > 0 then break end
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

local function review_comments(number)
    local text, code = A.capture({
        "gh", "api", "--paginate", "repos/" .. A.repo .. "/pulls/" .. number .. "/comments",
    })
    if code ~= 0 then A.die("gh api pull comments failed with " .. tostring(code)) end
    text = A.trim(text)
    if text == "" or text == "[]" then return {} end
    local ok, value = pcall(A.json.decode, text)
    if not ok then
        local merged = text:gsub("%]%s*%[", ",")
        ok, value = pcall(A.json.decode, merged)
        if not ok then A.die("gh api pull comments returned invalid JSON") end
    end
    if type(value) ~= "table" or value == A.json.null then return {} end
    return value
end

local promptPath = A.root .. "/prompts/" .. mode .. ".md"
local agentPrompt = A.root .. "/agents/" .. agent.id .. "/prompt.md"
if not A.isfile(promptPath) then A.die("Prompt not found: " .. promptPath) end
if not A.isfile(agentPrompt) then A.die("Prompt not found: " .. agentPrompt) end

local issueObj = nil
local prObj = nil
if mode ~= "translate-dict" then
    issueObj = A.json_out({
        "gh", "issue", "view", issue, "--repo", A.repo, "--json", "number,title,body,comments",
    }, "gh issue view")
    if prText:match("^%d+$") then
        prObj = A.json_out({
            "gh", "pr", "view", prText, "--repo", A.repo, "--json", "comments,reviews",
        }, "gh pr view")
    end
end

local stat, statCode = A.capture({ "git", "diff", "--stat", "origin/main", "HEAD" })
local names, namesCode = A.capture({ "git", "diff", "--name-only", "origin/main", "HEAD" })
if statCode ~= 0 or namesCode ~= 0 then
    stat, names = "", ""
end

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
if minimal then
    sb[#sb + 1] = modePrompt
    sb[#sb + 1] = ""
end
local skill = A.read(A.norm(A.root .. "/../../.agents/skills/alpaca/SKILL.md")) or ""
if skill:sub(1, 3) == "---" then
    local close = skill:find("\n---", 4, true)
    if close then
        local lineEnd = skill:find("\n", close + 4, true)
        if lineEnd then skill = skill:sub(lineEnd + 1) end
    end
end
if A.trim(skill) ~= "" then
    sb[#sb + 1] = A.trim(skill)
    sb[#sb + 1] = ""
end
sb[#sb + 1] = A.trim(A.read(agentPrompt) or "")
sb[#sb + 1] = ""
if not minimal then
    sb[#sb + 1] = modePrompt
    sb[#sb + 1] = ""
end
sb[#sb + 1] = "Reason: " .. A.env("ALPACA_REASON")
sb[#sb + 1] = "Cycle: " .. A.env("ALPACA_CYCLE") .. " of " .. A.env("ALPACA_MAX")
sb[#sb + 1] = "Branch: " .. A.env("ALPACA_BRANCH")
sb[#sb + 1] = ""
local prompts_bytes = sb_bytes()
if not minimal then
    sb[#sb + 1] = "## Issue " .. tostring(issueObj.number)
    sb[#sb + 1] = "### " .. tostring(issueObj.title or "")
    sb[#sb + 1] = ""
    if type(issueObj.body) == "string" and issueObj.body ~= "" then
        sb[#sb + 1] = A.trim(issueObj.body)
    end
    sb[#sb + 1] = ""
    append_thread(sb, "Issue comments", issueObj.comments, "createdAt", 12000)
    if prObj then
        append_thread(sb, "PR comments", prObj.comments, "createdAt", 12000)
        append_thread(sb, "PR reviews", prObj.reviews, "submittedAt", 6000)
        append_thread(sb, "PR line comments", review_comments(prText), "created_at", 6000)
    end
elseif mode == "pick-tests" then
    -- Only the latest directive: the pick must honor a direct request to run tests.
    local pool = {}
    local function add_pool(items, prop)
        for _, item in ipairs(rows_of(items)) do
            pool[#pool + 1] = { item = item, prop = prop }
        end
    end
    add_pool(issueObj.comments, "createdAt")
    if prObj then add_pool(prObj.comments, "createdAt") end
    table.sort(pool, function(a, b)
        return tostring(a.item[a.prop] or "") > tostring(b.item[b.prop] or "")
    end)
    sb[#sb + 1] = "## Latest directive"
    local found = false
    for _, entry in ipairs(pool) do
        local who = login_of(entry.item)
        local role = role_of(entry.item, who)
        if (role == "owner" or role == "peer") and A.mentions_agent(entry.item.body) then
            sb[#sb + 1] = "### " .. who .. " (" .. role .. ") " .. tostring(entry.item[entry.prop] or "")
            sb[#sb + 1] = A.clip(A.trim(entry.item.body), 2000)
            sb[#sb + 1] = ""
            found = true
            break
        end
    end
    if not found then
        sb[#sb + 1] = "(none)"
        sb[#sb + 1] = ""
    end
end
local threads_bytes = sb_bytes()
if mode ~= "translate-dict" then
    sb[#sb + 1] = "## Diff against origin/main"
    if mode == "pick-tests" then
        -- Generated documentation is most of a branch diff and pushed the source
        -- files out of the limit; the pick needs the source files.
        local function without_docs(text)
            local kept, omitted = {}, 0
            for _, line in ipairs(A.lines(text)) do
                if line:match("^docs/") then omitted = omitted + 1 else kept[#kept + 1] = line end
            end
            return table.concat(kept, "\n"), omitted
        end
        local statKept, statOmitted = without_docs(stat)
        local namesKept, namesOmitted = without_docs(names)
        sb[#sb + 1] = A.limit(statKept, 150)
        sb[#sb + 1] = A.limit(namesKept, 200)
        if statOmitted + namesOmitted > 0 then
            sb[#sb + 1] = "(docs/ files omitted: " .. namesOmitted .. ")"
        end
    else
        sb[#sb + 1] = A.limit(stat, 150)
        sb[#sb + 1] = A.limit(names, 200)
    end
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
    sb[#sb + 1] = A.limit(pending, 200)
    sb[#sb + 1] = "## Uncommitted public BSL diff"
    sb[#sb + 1] = A.limit(diff, 800)
end

if mode == "explain-build" then
    local log = A.read(A.out .. "/build-log.txt")
    sb[#sb + 1] = ""
    sb[#sb + 1] = "BigFloppa result: " .. A.env("DOWNSTREAM_RESULT")
    sb[#sb + 1] = "BigFloppa url: " .. A.env("DOWNSTREAM_URL")
    sb[#sb + 1] = "## Build log"
    sb[#sb + 1] = A.limit(log or "log unavailable", 800)
end

if mode == "judge-tests" or mode == "release" then
    local summary = A.read(A.out .. "/tests-summary.md")
    sb[#sb + 1] = ""
    sb[#sb + 1] = "## Test results"
    sb[#sb + 1] = brief_log(summary or "summary unavailable")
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
    sb[#sb + 1] = A.limit(latestStat, 150)
end

local task = table.concat(sb, "\n") .. "\n"
A.write(A.out .. "/task.md", task)
print("Wrote task.md for " .. mode .. " (" .. #task .. " bytes; prompts=" .. prompts_bytes
    .. ", threads=" .. (threads_bytes - prompts_bytes)
    .. ", diff=" .. (diff_bytes - threads_bytes)
    .. ", extras=" .. (#task - diff_bytes) .. ")")
os.exit(0)
