-- Queue a GitHub comment or approve. The Jenkins job publishes the queue after the session.
local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then src = src:sub(2) end
src = src:gsub("\\", "/")
local here = src:match("^(.*)/[^/]+$") or "."
local A = dofile(here .. "/../../lib/alpaca.lua")
local json = A.json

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
    return A.trim(A.read(A.out .. "/mode.txt") or ""):lower()
end

local function caller()
    local id = A.trim(A.env("ALPACA_AGENT"))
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

local function queue(text, verdict)
    A.mkdirs(A.out)
    A.write(A.out .. "/comment.md", text)
    A.write(A.out .. "/say-queued.txt", "1\n")
    if verdict and verdict ~= "" then
        A.write(A.out .. "/verdict.txt", verdict .. "\n")
    else
        os.remove(A.out .. "/verdict.txt")
    end
end

local say_tool = {
    name = "say",
    description = "Ставит обычный комментарий в очередь. Задание опубликует его после сессии от имени этого агента. Текст — обычный русский, без служебных пометок.",
    inputSchema = schema({
        text = { type = "string", description = "текст комментария" },
        again = {
            type = "boolean",
            description = "только разбор тестов: true просит повторить прогон (retrigger), false останавливает (stop)",
        },
    }, { "text" }),
    call = function(args)
        local mode = mode_name()
        if silent_modes[mode] then
            return nil, "в этом режиме комментарий через say не пишется"
        end
        local text, extra = text_of(args.text)
        if not text then return nil, extra end
        local agent = caller()
        local verdict = nil
        if mode == "analyze" or (mode == "" and agent and agent.id == "ksenia") then
            verdict = "talk"
        elseif mode == "review" or (mode == "" and agent and agent.id == "ruslan") then
            verdict = "changes"
        elseif mode == "judge-tests" then
            verdict = args["again"] == true and "retrigger" or "stop"
        end
        queue(text, verdict)
        if type(extra) == "number" and extra > 0 then
            return "комментарий поставлен в очередь, секреты убраны"
        end
        return "комментарий поставлен в очередь"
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
        local verdict = "approve"
        if mode == "analyze" then verdict = "accept" end
        queue(text, verdict)
        if type(extra) == "number" and extra > 0 then
            return "approve поставлен в очередь, секреты убраны"
        end
        return "approve поставлен в очередь"
    end,
}

return { say_tool, approve_tool }
