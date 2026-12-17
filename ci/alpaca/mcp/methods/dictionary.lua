local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/")
local A = dofile(here .. "/../../lib/alpaca.lua")
local file = A.norm(A.root .. "/../../service/dictionaries/en.json")

local function lookup(args)
    local dict = A.json.decode(assert(A.read(file)))
    local result = {}
    for key, value in pairs(dict) do
        if key == args.text or value == args.text or (args.text == "" and A.trim(value) == "") then
            result[#result + 1] = key .. " = " .. value
        end
    end
    table.sort(result)
    return #result > 0 and table.concat(result, "\n") or "Нет совпадений"
end

-- Preserve key order, whitespace and escapes. Verify the entire new dictionary
-- before replacing the old file. Each batch must apply in full.
local function apply(args)
    if A.session("ALPACA_MODE") ~= "translate-dict" then return nil, "wrong mode" end
    local entries = args.entries
    if type(entries) ~= "table" or not next(entries) then return nil, "empty batch" end
    local raw = assert(A.read(file))
    local dict = A.json.decode(raw)
    local n = 0
    for key, value in pairs(entries) do
        if type(dict[key]) ~= "string" or A.trim(dict[key]) ~= "" or type(value) ~= "string"
            or A.trim(value) == "" or value:find("[%c]") or (not key:find("%s") and value:find("%s")) then
            return nil, "invalid or non-empty key: " .. tostring(key)
        end
        n = n + 1
    end
    local updated = raw:gsub('([^\r\n]+)', function(line)
        local prefix, key, tail = line:match('^(%s*(".*")%s*:%s*)"%s*"(%s*,?%s*)$')
        if prefix then
            local value = entries[A.json.decode(key)]
            if value then return prefix .. A.json.encode(value) .. tail end
        end
        return line
    end)
    local nextDict = A.json.decode(updated)
    for k, v in pairs(dict) do
        if nextDict[k] ~= (entries[k] or v) then return nil, "batch mismatch: " .. k end
    end
    if raw ~= A.read(file) then return nil, "dictionary changed" end
    A.atomic(file, updated)
    return "Переведено: " .. n
end

return {
    { name = "dictionary_lookup", description = "Точный поиск RU или EN. Пустая строка показывает незаполненные ключи.",
        inputSchema = { type = "object", properties = { text = { type = "string" } }, required = A.json.array({"text"}) },
        call = lookup },
    { name = "dictionary_apply", description = "Заполняет пустые ключи. entries — объект из пар русский ключ и английский перевод.",
        inputSchema = { type = "object", properties = { entries = { type = "object", additionalProperties = { type = "string" } } },
            required = A.json.array({"entries"}) }, call = apply },
}
