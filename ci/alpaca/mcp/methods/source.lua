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
                    or p:match("%.md$") or p:match("%.json$") or p:match("%.yml$"))) then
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
    local refs=A.lines(A.read(A.out.."/report-refs.txt") or "")
    if #refs==0 then return "Нет сборок в задаче" end
    if not args.ref or args.ref=="" then return table.concat(refs,"\n") end
    local query=A.trim(tostring(args.ref))
    local id=query:lower():match("^pipeline%s*#(%d+)$") or query:match("^#?(%d+)$")
        or query:match("/%-/pipelines/(%d+)/?$")
    local matches={}
    for i,ref in ipairs(refs) do
        if i>4 then break end
        local body=A.read(A.out.."/report-"..i..".txt") or ""
        local first,sha,branch=body:match("^([^\r\n]+)[\r\n]+%S+ (%x+) ([^\r\n]*)")
        if id and ref=="pipeline#"..id then
            if body:match("^[^\r\n]+")~=ref then return nil,"report unavailable" end
            matches={{ref=ref,body=body}}
            break
        elseif first==ref and (branch==query or (#query>=7 and sha:sub(1,#query)==query:lower())) then
            matches[#matches+1]={ref=ref,body=body}
        end
    end
    if #matches==0 then return nil,"Нет такого отчёта. Доступны "..table.concat(refs,", ") end
    if #matches>1 then
        local names={}
        for _,m in ipairs(matches) do names[#names+1]=m.ref end
        return "Уточни ref по номеру пайплайна. Подходят "..table.concat(names,", ")
    end
    if not args.text or args.text=="" then return matches[1].body end
    local found={}
    local job=args.text:match("^#(%d+)$")
    for _,row in ipairs(A.lines(matches[1].body)) do
        if job and row:match("#"..job.."%f[%D]") or not job and row:lower():find(args.text:lower(),1,true) then
            found[#found+1]=row
        end
    end
    if job and #found>0 then
        local data=A.read(A.out.."/report-check.json")
        if data then
            local result=A.json.decode(data)
            local count=#found
            for _,row in ipairs(A.lines(result.details)) do
                if row:match("^#"..job.." ") then found[#found+1]="Контроль по исходному журналу "..row end
            end
            if #found>count then A.atomic(A.out.."/reviewed-job-"..job,result.sha) end
        end
    end
    return #found>0 and table.concat(found,"\n") or "Совпадений нет"
end
add("gitlab_report","Отчёты задачи. Без ref перечисляет пайплайны. ref принимает pipeline#123, номер, ссылку, SHA от 7 символов или ветку. text вида #1912 выбирает задание. Следующую страницу запрашивай только при указании page= в конце.",{ref="string",text="string"},{},report)

add("compare_failures","Сравнить распознанные падения двух заданий по номеру. Совпадение скрытых значений не проверяется.",
    {left="integer",right="integer"},{"left","right"},function(args)
    local left,right=tonumber(args.left),tonumber(args.right)
    if not left or not right or left==right then return nil,"Нужны два разных задания" end
    local groups={[left]={},[right]={}}
    for _,ref in ipairs(A.lines(A.read(A.out.."/report-refs.txt") or "")) do
        local body=report({ref=ref}) or ""
        for _,line in ipairs(A.lines(body)) do
            local id,detail=line:match("^%S+ #(%d+) failed [^|]*| (.+)$")
            local bucket=groups[tonumber(id)]
            if bucket and detail:find(" | ",1,true) then
                bucket[(detail:gsub(" %(%d+%) | "," | "))]=true
            end
        end
    end
    if not next(groups[left]) or not next(groups[right]) then
        return "Недостаточно диагностики по одному или обоим заданиям. Отсутствие ошибки в сводке не подтверждает успех."
    end
    local rows={}
    for detail in pairs(groups[left]) do
        rows[#rows+1]=(groups[right][detail] and "Оба" or "#"..left).." | "..detail
    end
    for detail in pairs(groups[right]) do
        if not groups[left][detail] then rows[#rows+1]="#"..right.." | "..detail end
    end
    table.sort(rows)
    return "Сравнение очищенных строк отчётов\n"..table.concat(rows,"\n")
end)

add("session_info", "Метрики провайдеров по номеру сборки и роли agent или release.",
    { agent = "string", build = "integer" }, {"agent", "build"}, function(args)
        local id, number = tostring(args.agent), tostring(args.build)
        if not id:match("^%w+$") or not number:match("^%d+$") then return nil, "invalid build" end
        local T = dofile(A.lib .. "/t3.lua")(A)
        return A.read(T.home() .. "/alpaca/sessions/" .. id .. "-" .. number .. ".jsonl") or "Нет метрик"
    end)
tools[#tools].agents = {"nikita"}

return tools
