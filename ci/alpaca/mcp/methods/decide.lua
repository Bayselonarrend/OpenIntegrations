-- Session decisions. The GitLab CI job still commits, opens the PR and starts tests
-- after the session. These tools only record that decision.
local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then src = src:sub(2) end
src = src:gsub("\\", "/")
local here = src:match("^(.*)/[^/]+$") or "."
local A = dofile(here .. "/../../lib/alpaca.lua")
local json = A.json
local R = dofile(A.lib .. "/results.lua")(A)
local C = dofile(A.lib .. "/changes.lua")(A)

local function schema(props, required)
    local out = {
        type = "object",
        properties = props,
        additionalProperties = false,
    }
    if required then out.required = json.array(required) end
    return out
end

local function mode_name()
    return A.session("ALPACA_MODE")
end

local function caller()
    local id = A.trim(A.session("ALPACA_AGENT"))
    if id == "" then return nil, "ALPACA_AGENT is empty" end
    local ok, agent = pcall(A.agent, id)
    if not ok then return nil, "unknown agent" end
    return agent
end

local function allowed(who)
    local agent, err = caller()
    if not agent then return nil, err end
    local row = who[mode_name()]
    if not row or not row[agent.id] then
        return nil, "в этом режиме метод недоступен"
    end
    return agent
end

local function prose(value, maxBytes)
    local text = tostring(value or ""):gsub("\r\n", "\n")
    text = A.trim(text)
    if text == "" then return nil, "пустой текст" end
    if #text > maxBytes then return nil, "текст длиннее " .. tostring(maxBytes) .. " символов" end
    local redacted
    text, redacted = A.redact(text)
    if text:sub(-1) ~= "\n" then text = text .. "\n" end
    return text, redacted
end

local function queued(name, redacted)
    if type(redacted) == "number" and redacted > 0 then
        return name .. " записан, секреты убраны"
    end
    return name .. " записан"
end

local commit_who = {
    edit = { vitaly = true },
    confirm = { polina = true },
    analyze = { ksenia = true },
    pipelines = { nikita = true },
    release = { ksenia = true },
}

local test_who = {
    ["pick-tests"] = { vitaly = true },
    confirm = { polina = true },
}

local function job_ok(value)
    local job = A.trim(tostring(value or ""))
    if job:lower() == "none" then return "none" end
    if C.valid_job(job) then return job end
    return nil
end

local commit_tool = {
    name = "commit_message",
    description = "Записывает текст коммита. Задание закоммитит им после сессии. Первая строка — что сделано. Сам git не вызывается.",
    inputSchema = schema({
        text = { type = "string", description = "текст коммита" },
    }, { "text" }),
    call = function(args)
        local agent, err = allowed(commit_who)
        if not agent then return nil, err end
        local text, redacted = prose(args.text, 4000)
        if not text then return nil, redacted end
        R.record("commit_message", text)
        return queued("commit_message", redacted)
    end,
}

local answer_tool = {
    name = "answer",
    description = "Ответ без правки кода. Задание опубликует его, только если после сессии дерево чистое. Первая строка — вывод: актуален ли issue, есть ли проблема и нужно ли её чинить.",
    inputSchema = schema({
        text = { type = "string", description = "текст ответа" },
    }, { "text" }),
    call = function(args)
        local agent, err = allowed({ edit = { vitaly = true } })
        if not agent then return nil, err end
        local text, redacted = prose(args.text, 30000)
        if not text then return nil, redacted end
        R.record("answer", text)
        return queued("answer", redacted)
    end,
}

local open_who = {
    edit = { vitaly = true },
    confirm = { polina = true },
    analyze = { ksenia = true },
    pipelines = { nikita = true },
    review = { ruslan = true },
}

local open_tool = {
    name = "open_pr",
    description = "Просит задание открыть черновик PR после сессии. Вызывай, когда владелец просит поправить что-то в твоей зоне и открыть pull request. В момент вызова PR не создаётся.",
    inputSchema = schema({}),
    call = function()
        local agent, err = allowed(open_who)
        if not agent then return nil, err end
        R.record("open_pr", "yes\n")
        return "open_pr записан"
    end,
}

local tests_tool = {
    name = "request_tests",
    description = "Просит задание прогнать тесты, при явном запросе, в том числе вместе с правкой. Само задание тестов не запускает и имя прогона не выбирает.",
    inputSchema = schema({}),
    call = function()
        local agent, err = allowed({ edit = { vitaly = true } })
        if not agent then return nil, err end
        R.record("request_tests", "yes\n")
        return "request_tests записан"
    end,
}

local job_tool = {
    name = "test_job",
    description = "Выбирает задание тестов OneScript RU. Допустимо none, OPITest/OpiSplitTests/<Библиотека>/OpiOsWinRu или OPITest/OpiFullTest/OpiOsWinRu. EN не передавай: задание добавит его само. Прогон стартует после сессии.",
    inputSchema = schema({
        job = { type = "string", description = "имя задания или none" },
    }, { "job" }),
    call = function(args)
        local agent, err = allowed(test_who)
        if not agent then return nil, err end
        local job = job_ok(args.job)
        if not job then return nil, "имя задания не подходит" end
        R.record("test_job", job .. "\n")
        return "test_job записан: " .. job
    end,
}

local feeling_tool = {
    name = "feeling",
    description = "Дописывает одну строку в feelings.txt этого агента: что повторилось и какой метод MCP это закрыл бы. Прежние строки не удаляет. Секреты, пароли и адреса туда не пиши.",
    inputSchema = schema({
        text = { type = "string", description = "одна строка" },
    }, { "text" }),
    call = function(args)
        local agent, err = caller()
        if not agent then return nil, err end
        local text = tostring(args.text or ""):gsub("\r\n", "\n")
        text = A.trim(text)
        if text == "" then return nil, "пустой текст" end
        if text:find("\n", 1, true) then return nil, "нужна одна строка" end
        if #text > 500 then return nil, "строка длиннее 500 символов" end
        local low = text:lower()
        if low:find("http://", 1, true) or low:find("https://", 1, true)
            or low:find("password", 1, true) or low:find("token", 1, true)
            or low:find("secret", 1, true) or low:find("gpgkey", 1, true)
            or low:find("bearer", 1, true) then
            return nil, "в строке секрет или адрес"
        end
        local redacted
        text, redacted = A.redact(text)
        if type(redacted) == "number" and redacted > 0 then
            return nil, "в строке секрет или адрес"
        end
        local path = A.root .. "/agents/" .. agent.id .. "/feelings.txt"
        local prev = A.read(path) or ""
        if prev ~= "" and prev:sub(-1) ~= "\n" then prev = prev .. "\n" end
        A.write(path, prev .. text .. "\n")
        return "feeling записан"
    end,
}

local yax = {
    name = "request_yaxunit",
    description = "Добавить проверку 1С к выбранным наборам. GitLab CI после сессии обновит серверные базы через BigFloppa и запустит YAxUnit RU/EN. Для Полины укажи набор через test_job.",
    inputSchema = schema({}),
    call = function()
        R.record("request_yaxunit", "server\n")
        return "Проверка 1С запрошена. Результат будет после сборки."
    end,
}

return { commit_tool, answer_tool, open_tool, tests_tool, job_tool, feeling_tool, yax }
