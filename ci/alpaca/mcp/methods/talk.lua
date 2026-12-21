-- Queue a GitLab comment or approve. The GitLab CI job publishes the queue after the session.
local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then src = src:sub(2) end
src = src:gsub("\\", "/")
local here = src:match("^(.*)/[^/]+$") or "."
local A = dofile(here .. "/../../lib/alpaca.lua")
local json = A.json
local R = dofile(A.lib .. "/results.lua")(A)

local function schema(props, required)
    local out = {
        type = "object",
        properties = props,
        additionalProperties = false,
    }
    if required then out.required = json.array(required) end
    return out
end

local silent_modes = {
    ["pick-tests"] = true,
    ["translate-dict"] = true,
}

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

local function text_of(value)
    local text = tostring(value or ""):gsub("\r\n", "\n")
    text = A.trim(text)
    if text == "" then return nil, "пустой текст" end
    if #text > 30000 then return nil, "текст длиннее 30000 символов" end
    local redacted
    text, redacted = A.redact(text)
    if not text:find("<!-- alpaca -->", 1, true) then
        text = "<!-- alpaca -->\n\n" .. text
    end
    if text:sub(-1) ~= "\n" then text = text .. "\n" end
    return text, redacted
end

local function review_error(text,mode)
    local file=A.read(A.out.."/report-check.json")
    if not file then return end
    local result=json.decode(file)
    if not result.passed then return "Повтор на исходных данных не подтверждён. Верни задачу Никите через say." end
    if not dofile(A.lib.."/report-review.lua")(A).evidence(result,text,mode) then
        return "Запроси gitlab_report с text=#номер для каждого исходного задания. Включи в заключение все #номера, состояния и коды. Для accept нужны также разделы «Исходная цель» и «Осталось»."
    end
end

local say_tool = {
    name = "say",
    description = "Сохраняет комментарий локально в результате сессии. После проверки задание GitLab CI публикует его от имени агента. Для выбора исполнителя используй handoff.",
    inputSchema = schema({
        text = { type = "string", description = "текст комментария" },
        completed = {type="boolean",description="Только для полностью выполненного поручения без MR и без следующего исполнителя. Оркестратор уведомит владельца в issue."},
        audience = { type = "string", enum = json.array({"user","team"}),
            description = "user — ответ в Issue, может попасть на GitHub. team — техническая заметка в MR или внутренней переписке. Ревью остаётся в MR." },
    }, { "text" }),
    call = function(args)
        local mode = mode_name()
        if silent_modes[mode] then
            return nil, "в этом режиме комментарий через say не пишется"
        end
        local text, extra = text_of(args.text)
        if not text then return nil, extra end
        if mode=="confirm" and A.mentioned(A.agent("ruslan"),text) then
            local reason=review_error(text,mode)
            if reason then return nil,reason end
        end
        if args.completed and (A.mentions_agent(text) or mode=="review" or (A.read(A.out.."/pr.txt") or ""):match("%d+")) then
            return nil,"Для передачи агенту или работы с MR не указывай completed."
        end
        R.record("say", text, args.audience,args.completed)
        if type(extra) == "number" and extra > 0 then
            return "комментарий поставлен в очередь, секреты убраны"
        end
        return "комментарий поставлен в очередь"
    end,
}

local handoff_tool = {
    name="handoff",
    description="Сохраняет локальный результат и одного следующего исполнителя. После проверки воркер GitLab CI добавит упоминание и опубликует поручение от имени агента в MR или внутренней заметке. Сам метод к GitLab не обращается.",
    inputSchema=schema({
        next_agent={type="string",enum=json.array({"nikita","polina","vitaly","ruslan","ksenia"})},
        text={type="string",description="Что проверено, что осталось и конкретный следующий шаг. Без упоминаний и секретов."},
    },{"next_agent","text"}),
    call=function(args)
        if type(args.next_agent)~="string" or type(args.text)~="string" or args.text:find("@",1,true) then
            return nil,"Укажи next_agent и текст без упоминаний."
        end
        local text,extra=text_of(args.text)
        if not text then return nil,extra end
        if mode_name()=="confirm" and args.next_agent=="ruslan" then
            local reason=review_error(text,"confirm")
            if reason then return nil,reason end
        end
        R.record("say",text,"team",false,args.next_agent)
        return "Результат и исполнитель сохранены для проверки воркером."
    end,
}

local approve_tool = {
    name = "approve",
    description = "Ставит в очередь одобрение: review APPROVE в обычном PR или подтверждение текущего шага в release gate. Задание отправит его после сессии, если агенту разрешён approve.",
    inputSchema = schema({
        text = { type = "string", description = "текст одобрения" },
    }, { "text" }),
    call = function(args)
        local mode = mode_name()
        if mode == "judge-tests" or silent_modes[mode] or mode == "confirm"
            or mode == "explain-build" or mode == "pipelines" then
            return nil, "в этом режиме approve не ставится"
        end
        local agent, err = caller()
        if not agent then return nil, err end
        local releaseGate = mode == "release" and agent.id == "nikita"
        if agent.approve ~= true and not releaseGate then return nil, "этому агенту approve не разрешён" end
        local text, extra = text_of(args.text)
        if not text then return nil, extra end
        local reason=review_error(text,mode)
        if reason then return nil,reason end
        R.record("approve", text)
        if type(extra) == "number" and extra > 0 then
            return "approve поставлен в очередь, секреты убраны"
        end
        return "approve поставлен в очередь"
    end,
}

local wait_tool = {
    name = "wait_for_human",
    description = "Остановить работу до ответа владельца. Отменяет другие решения и правки сессии. Укажи подтверждённую причину и требуемое действие без секретов и упоминаний.",
    inputSchema = schema({text={type="string",description="Что проверено и что должен сделать владелец"}},{"text"}),
    call = function(args)
        local text = type(args.text)=="string" and A.trim(args.text) or ""
        if text=="" or #text>2000 or text:find("@",1,true) then
            return nil,"Нужен текст без упоминаний до 2000 байт"
        end
        R.record("wait_for_human",(A.redact(text)))
        return "Запрошена пауза. Заверши сессию."
    end,
}

return { say_tool, approve_tool, wait_tool, handoff_tool }
