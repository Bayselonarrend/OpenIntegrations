-- Bounded reads of repository sources. Paths come from the Git index,
-- never from shell arguments supplied by the model.
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/")
local A = dofile(here .. "/../../lib/alpaca.lua")
local C = dofile(A.lib .. "/changes.lua")(A)
local root = A.abspath(A.root .. "/../..")
local tools = {}
local function add(name, description, fields, required, call)
    local props = {}
    for key, kind in pairs(fields) do props[key] = { type = kind } end
    tools[#tools + 1] = { name = name, description = description, call = call,
        inputSchema = { type = "object", properties = props, required = A.json.array(required), additionalProperties = false } }
end

local function integer(value, default, max)
    return math.max(1, math.min(max, math.floor(tonumber(value) or default)))
end

local function paths(prefix)
    local args = { "git", "-C", root, "ls-files", "-z", "--stage" }
    if prefix and prefix:match("^src/ru/BSL") then args[#args + 1] = "src/ru/BSL" end
    local data, code = A.capture(args)
    assert(code == 0, "git ls-files failed")
    local list = {}
    for record in data:gmatch("[^%z]+") do
        local path = record:match("^100%d+ %x+ 0\t(.+)$")
        if path and not path:find("^ci/alpaca/out/") and not path:match("^%.agents/mcp/")
            and not path:find("..", 1, true) and not path:find("[%c:]") then
            list[path] = true
        end
    end
    return list
end

local function read(path)
    if not path:match("%.[%w]+$") or path:match("%.gpg$") then return end
    local file = root .. "/" .. path
    if (A.filesize(file) or 0) > 8000000 then return end
    local data = C.source(file)
    if data and not data:find("\0", 1, true) then return data end
end

local function excerpt(data, first, count, query, path, out)
    local n = 0
    for line in (data .. "\n"):gmatch("(.-)\n") do
        n = n + 1
        if n >= first and (not query or line:find(query, 1, true)) then
            out[#out + 1] = path .. ":" .. n .. ": " .. A.clip(line:gsub("\r$", ""), 480)
            if #out >= count then return end
        end
    end
end

add("find_text", "Ищет подстроку в отслеживаемом файле или каталоге. По умолчанию src/ru/BSL. До 40 совпадений.",
    { path = "string", text = "string", limit = "integer" }, { "text" }, function(args)
        local path, query = args.path or "src/ru/BSL", args.text
        if type(query) ~= "string" or query == "" then return nil, "text required" end
        path = path:gsub("/+$", "")
        local files, out, limit = {}, {}, integer(args.limit, 12, 40)
        for p in pairs(paths(path)) do
            if p == path or (p:sub(1, #path + 1) == path .. "/" and not C.generated(p)
                and (p:match("%.bsl$") or p:match("%.os$") or p:match("%.lua$") or p:match("%.rs$")
                    or p:match("%.md$") or p:match("%.json$") or p:match("%.groovy$") or p:match("%.jenkinsfile$"))) then
                files[#files + 1] = p
            end
        end
        table.sort(files)
        for _, p in ipairs(files) do
            local data = read(p)
            if data and data:find(query, 1, true) then excerpt(data, 1, limit, query, p, out) end
            if #out >= limit then break end
        end
        return #out > 0 and table.concat(out, "\n") or "Нет совпадений"
    end)

add("read_range", "Строки отслеживаемого текстового файла с номерами. До 120 строк.",
    { path = "string", first = "integer", count = "integer" }, { "path", "first" }, function(args)
        if not paths(args.path)[args.path] then return nil, "unknown path" end
        local data = read(args.path)
        if not data then return nil, "not a readable source" end
        local out = {}
        excerpt(data, integer(args.first, 1, 10000000), integer(args.count, 40, 120), nil, "", out)
        return table.concat(out, "\n")
    end)

local function method(path, name)
    local data = read(path)
    if not data then return path .. " missing" end
    local lines, n, active = {}, 0, false
    for line in (data .. "\n"):gmatch("(.-)\n") do
        n = n + 1
        local head = line:match("^%s*Функция%s+([^%s%(]+)") or line:match("^%s*Процедура%s+([^%s%(]+)")
        if head == name then active = true end
        if active then
            lines[#lines + 1] = n .. " " .. line
            if line:match("^%s*КонецФункции") or line:match("^%s*КонецПроцедуры") then break end
        end
    end
    return path .. "\n" .. (#lines == 0 and ("Нет метода " .. name) or table.concat(lines, "\n"))
end

local function bsl(args, related)
    local lib, name = args.library, args.method
    if type(lib) ~= "string" or not lib:match("^[%w_\128-\255]+$") or type(name) ~= "string" then
        return nil, "library without OPI_ and method required"
    end
    local prefix = "src/ru/BSL/"
    local tests = prefix .. "Tests/src/CommonModules/"
    local api = prefix .. "OpenIntegrations/src/CommonModules/OPI_" .. lib .. "/Module.bsl"
    local result = method(api, name)
    if not related then return result end
    local test = lib .. "_" .. name
    local function brief(body) return #body > 3800 and (A.clip(body, 3800) .. "\n... read_range") or body end
    return brief(result) .. "\n" .. brief(method(tests .. "OPIt_" .. lib .. "/Module.bsl", test))
        .. "\n" .. brief(method(tests .. "OPI_ПолучениеДанныхТестов/Module.bsl", "Проверка_" .. test))
end

local params = { library = "string", method = "string" }
add("bsl_method", "Метод OPI_* по библиотеке без префикса и точному имени.", params, {"library", "method"}, function(args) return bsl(args, false) end)
add("bsl_related", "Метод, атомарный тест и проверка из русской BSL.", params, {"library", "method"}, function(args) return bsl(args, true) end)

add("task_context", "Без аргументов возвращает directive. section: body, history, changes, verification, directive. Для history и changes first задаёт индекс.",
    { section = "string", first = "integer", offset = "integer" }, {}, function(args)
        local ctx = A.json.decode(A.read(A.out .. "/context.json") or "{}")
        local value = ctx[args.section or "directive"]
        if not value then return nil, "unknown section" end
        if args.section == "changes" or args.section == "history" then
            local first = integer(args.first, 1, 100000)
            local slice = {}
            for i = first, math.min(first + 9, #value) do slice[#slice + 1] = value[i] end
            value = { total = #value, rows = A.json.array(slice) }
        end
        local data = type(value) == "string" and value or A.json.encode(value)
        local offset = integer(args.offset, 1, #data + 1)
        while offset > 1 and (data:byte(offset) or 0) >= 128 and data:byte(offset) < 192 do offset = offset - 1 end
        return data:sub(offset)
    end)

add("test_failures", "Отрывок журнала прогона с указанной подстрокой. Без text возвращает сводку.",
    { text = "string" }, {}, function(args)
        local log = A.read(A.out .. "/tests-summary.md") or A.read(A.out .. "/build-log.txt")
        if not log then return nil, "no log" end
        if not args.text then return (A.redact(C.log(log))) end
        local out = {}
        excerpt(log, 1, 15, args.text, "", out)
        return (A.redact(table.concat(out, "\n")))
    end)

add("changed_methods", "Изменённые методы BSL по сохранённым диапазонам diff. До 20 модулей, без удалённых методов.", {}, {}, function()
    local ctx = A.json.decode(A.read(A.out .. "/context.json") or "{}")
    return table.concat(ctx.methods or {}, "\n")
end)

local function report(args)
        local refs = A.lines(A.read(A.out .. "/report-refs.txt") or "")
        if not args.ref then return #refs > 0 and table.concat(refs, "\n") or "Нет сборок в задаче" end
        for i, ref in ipairs(refs) do
            if ref == args.ref and i <= 4 then
                local report = A.read(A.out .. "/report-" .. i .. ".txt")
                if not report or report:match("^[^\r\n]+") ~= ref then return nil, "report unavailable" end
                if not args.text or args.text == "" then return report end
                local found = {}
                for _, row in ipairs(A.lines(report)) do
                    if row:lower():find(args.text:lower(), 1, true) then found[#found+1] = row end
                end
                return #found > 0 and table.concat(found, "\n") or "Совпадений нет"
            end
        end
        return nil, "unknown build reference"
    end
add("gitlab_report","Результат GitLab CI, задания и упавшие тесты. Без ref перечисляет pipeline#номер.",{ref="string",text="string"},{},report)
add("jenkins_report","Совместимость с историческими сеансами.",{ref="string",text="string"},{},report)

add("session_info", "Метрики провайдеров по номеру сборки и роли agent или release.",
    { agent = "string", build = "integer" }, {"agent", "build"}, function(args)
        local id, number = tostring(args.agent), tostring(args.build)
        if not id:match("^%w+$") or not number:match("^%d+$") then return nil, "invalid build" end
        local T = dofile(A.lib .. "/t3.lua")(A)
        return A.read(T.home() .. "/alpaca/sessions/" .. id .. "-" .. number .. ".jsonl") or "Нет метрик"
    end)
tools[#tools].agents = {"nikita"}

return tools
