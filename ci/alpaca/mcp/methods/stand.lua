-- Stand ports and the compose file of a running service.
local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then src = src:sub(2) end
src = src:gsub("\\", "/")
local here = src:match("^(.*)/[^/]+$") or "."
local json = dofile(here .. "/../../lib/json.lua")

local ports = { 21, 389, 1433, 2121, 2222, 3306, 5432, 8123, 9000, 9001, 18080, 19090, 25575, 27017 }

local function schema(props, required)
    local out = { type = "object", properties = props, additionalProperties = false }
    if required then out.required = json.array(required) end
    return out
end

local function capture(cmd)
    local p = io.popen(cmd, "r")
    if not p then return nil, "cannot start process" end
    local text = p:read("*a") or ""
    p:close()
    return text
end

local function redact(text)
    local function hide(line)
        return line:gsub("([Pp]assword%s*[:=]%s*)(%S+)", "%1***")
            :gsub("([Ss]ecret%s*[:=]%s*)(%S+)", "%1***")
            :gsub("([Tt]oken%s*[:=]%s*)(%S+)", "%1***")
            :gsub("([Kk]ey%s*[:=]%s*)(%S+)", "%1***")
    end
    local rows = {}
    text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        rows[#rows + 1] = hide(line)
    end
    return table.concat(rows, "\n")
end

local function quote(s)
    return '"' .. tostring(s):gsub('"', '""') .. '"'
end

local ports_tool = {
    name = "stand_ports",
    agents = { "nikita" },
    description = "Проверяет порты стенда на 127.0.0.1 и возвращает, какие закрыты. Секретов в ответе нет.",
    inputSchema = schema({}),
    call = function()
        local closed = {}
        for _, port in ipairs(ports) do
            local cmd = "powershell -NoProfile -ExecutionPolicy Bypass -Command "
                .. quote("$c=New-Object Net.Sockets.TcpClient; $ok=$false; try { $w=$c.BeginConnect('127.0.0.1',"
                .. port .. ",$null,$null); $ok=$w.AsyncWaitHandle.WaitOne(800,$false) -and $c.Connected } catch { $ok=$false }; $c.Close(); if(-not $ok){ exit 1 }")
            local p = io.popen(cmd .. " >nul 2>&1 && echo OPEN || echo CLOSED", "r")
            local text = ""
            if p then
                text = p:read("*a") or ""
                p:close()
            end
            if text:find("CLOSED", 1, true) then
                closed[#closed + 1] = tostring(port)
            end
        end
        if #closed == 0 then return "все порты открыты" end
        return "закрыты: " .. table.concat(closed, ", ")
    end,
}

local compose_tool = {
    name = "stand_compose",
    agents = { "nikita" },
    description = "Возвращает compose-проект контейнера и текст его конфига. Пароли, секреты и токены в тексте заменены.",
    inputSchema = schema({
        name = { type = "string", description = "имя контейнера или сервиса" },
    }, { "name" }),
    call = function(args)
        local name = tostring(args.name or "")
        if not name:match("^[%w][%w_.%-]*$") or #name > 80 then return nil, "bad name" end
        local raw = capture("docker inspect " .. quote(name))
        local ok, data = pcall(json.decode, raw or "")
        if not ok or type(data) ~= "table" or type(data[1]) ~= "table" then
            return nil, "container not found"
        end
        local labels = data[1].Config and data[1].Config.Labels or {}
        local project = labels["com.docker.compose.project"] or ""
        local workdir = labels["com.docker.compose.project.working_dir"] or ""
        local config = labels["com.docker.compose.project.config_files"] or ""
        if project == "" then return nil, "container has no compose project" end
        local body = ""
        if config and config ~= "" then
            local f = io.open(config, "rb")
            if f then
                body = redact(f:read("*a") or "")
                f:close()
            else
                body = "конфиг не прочитан"
            end
        end
        return table.concat({
            "project: " .. project,
            "workdir: " .. (workdir or ""),
            "config: " .. (config or ""),
            "",
            body,
        }, "\n")
    end,
}

return { ports_tool, compose_tool }
