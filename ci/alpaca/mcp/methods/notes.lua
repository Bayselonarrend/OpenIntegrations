-- Note pages for the Alpaca agents. A later feeling becomes another file in this directory.
local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then src = src:sub(2) end
src = src:gsub("\\", "/")
local here = src:match("^(.*)/[^/]+$") or "."
local json = dofile(here .. "/../../lib/json.lua")

local function schema(props, required)
    local out = {
        type = "object",
        properties = props,
        additionalProperties = false,
    }
    if required then out.required = json.array(required) end
    return out
end

local agent_prop = {
    type = "string",
    description = "id агента: vitaly, polina, ruslan, ksenia, nikita",
}
local page_prop = {
    type = "string",
    description = "имя страницы латиницей, без каталога и без .md",
}

local function lower(s)
    local out = {}
    local i = 1
    local n = #s
    while i <= n do
        local b = s:byte(i)
        if b < 128 then
            out[#out + 1] = string.char(b):lower()
            i = i + 1
        elseif b == 0xD0 or b == 0xD1 then
            local b2 = s:byte(i + 1)
            if not b2 then
                out[#out + 1] = string.char(b)
                break
            end
            local cp = (b % 32) * 64 + (b2 % 64)
            if cp >= 0x410 and cp <= 0x42F then cp = cp + 0x20
            elseif cp == 0x401 then cp = 0x451 end
            out[#out + 1] = string.char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
            i = i + 2
        else
            local len = 1
            if b >= 0xF0 then len = 4
            elseif b >= 0xE0 then len = 3
            elseif b >= 0xC0 then len = 2 end
            if i + len - 1 > n then len = n - i + 1 end
            out[#out + 1] = s:sub(i, i + len - 1)
            i = i + len
        end
    end
    return table.concat(out)
end

local function agent_id(value)
    local id = lower(tostring(value or ""))
    if not id:match("^[a-z][a-z0-9_%-]*$") or #id > 31 then return nil end
    return id
end

local function page_slug(value)
    local slug = tostring(value or ""):gsub("%.md$", "")
    if not slug:match("^[A-Za-z0-9][A-Za-z0-9_%-]*$") or #slug > 81 then return nil end
    return slug
end

local function known_agent(ctx, id)
    local path = ctx.agents .. "/" .. id .. "/agent.json"
    local f = io.open(path, "rb")
    if not f then return false end
    f:close()
    return true
end

local function title_of(text, slug)
    local line = tostring(text or ""):match("^[^\n]*") or ""
    local title = line:match("^#+%s+(.+)$")
    if title and title ~= "" then return title end
    return slug
end

local function isdir(path)
    local line
    if package.config:sub(1, 1) == "\\" then
        line = "pushd \"" .. path:gsub("/", "\\"):gsub("\"", "\"\"") .. "\" >nul 2>&1 && popd && echo DIR"
    else
        line = "test -d '" .. path:gsub("'", "'\\''") .. "' && echo DIR"
    end
    local p = io.popen(line, "r")
    if not p then return false end
    local text = p:read("*a") or ""
    p:close()
    return text:find("DIR", 1, true) ~= nil
end

local function pages(ctx, id)
    local dir = ctx.notes .. "/" .. id
    local names = {}
    if not isdir(dir) then return names end
    local line
    if package.config:sub(1, 1) == "\\" then
        line = "cmd /d /c dir /b /a-d \"" .. (dir .. "\\*.md"):gsub("\"", "\"\"") .. "\" 2>nul"
    else
        line = "find '" .. dir:gsub("'", "'\\''") .. "' -mindepth 1 -maxdepth 1 -type f -name '*.md' 2>/dev/null"
    end
    local p = io.popen(line, "r")
    if not p then return names end
    local text = p:read("*a") or ""
    p:close()
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
    local i = 1
    while i <= #text do
        local j = text:find("\n", i, true)
        local row = j and text:sub(i, j - 1) or text:sub(i)
        row = row:gsub("^%s+", ""):gsub("%s+$", ""):gsub("\\", "/")
        local file = row:match("([^/]+)$")
        local slug = file and page_slug(file:gsub("%.md$", ""))
        if slug and file:lower():match("%.md$") then
            names[#names + 1] = slug
        end
        if not j then break end
        i = j + 1
    end
    table.sort(names)
    return names
end

local function agent_ids(ctx, only)
    if only then return { only } end
    local names = {}
    local function take(dir)
        if not isdir(dir) then return end
        local line
        if package.config:sub(1, 1) == "\\" then
            line = "cmd /d /c dir /b /ad " .. '"' .. dir:gsub('"', '""') .. '"'
        else
            line = "find " .. "'" .. dir:gsub("'", "'\\''") .. "' -mindepth 1 -maxdepth 1 -type d"
        end
        local p = io.popen(line, "r")
        if not p then return end
        local text = p:read("*a") or ""
        p:close()
        text = text:gsub("\r", "")
        for row in (text .. "\n"):gmatch("(.-)\n") do
            local name = row:gsub("\\", "/"):match("([^/]+)$")
            name = agent_id(name)
            if name and known_agent(ctx, name) then names[name] = true end
        end
    end
    take(ctx.agents)
    local ids = {}
    for id in pairs(names) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

local function read_page(ctx, id, slug)
    local path = ctx.notes .. "/" .. id .. "/" .. slug .. ".md"
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a") or ""
    f:close()
    if text:sub(1, 3) == "\239\187\191" then text = text:sub(4) end
    return text
end

local list_tool = {
    name = "notes_list",
    description = "Список страниц заметок агентов. Без agent возвращает все каталоги.",
    inputSchema = schema({ agent = agent_prop }),
    call = function(args, ctx)
        local only = nil
        if args.agent and args.agent ~= "" then
            only = agent_id(args.agent)
            if not only or not known_agent(ctx, only) then return nil, "unknown agent" end
        end
        local lines = {}
        for _, id in ipairs(agent_ids(ctx, only)) do
            lines[#lines + 1] = id
            local found = pages(ctx, id)
            if #found == 0 then
                lines[#lines + 1] = "- (пусто)"
            else
                for _, slug in ipairs(found) do
                    local text = read_page(ctx, id, slug) or ""
                    lines[#lines + 1] = "- " .. slug .. " — " .. title_of(text, slug)
                end
            end
        end
        if #lines == 0 then return "страниц нет" end
        return table.concat(lines, "\n")
    end,
}

local search_tool = {
    name = "notes_search",
    description = "Ищет подстроку в страницах заметок. Регистр не важен. Возвращает агента, страницу и фрагмент.",
    inputSchema = schema({
        query = { type = "string", description = "что искать" },
        agent = agent_prop,
    }, { "query" }),
    call = function(args, ctx)
        local query = lower(tostring(args.query or ""))
        if #query < 2 then return nil, "query is too short" end
        local only = nil
        if args.agent and args.agent ~= "" then
            only = agent_id(args.agent)
            if not only or not known_agent(ctx, only) then return nil, "unknown agent" end
        end
        local hits = {}
        for _, id in ipairs(agent_ids(ctx, only)) do
            for _, slug in ipairs(pages(ctx, id)) do
                local text = read_page(ctx, id, slug) or ""
                local folded = lower(text)
                local at = folded:find(query, 1, true)
                if at then
                    local from = at - 80
                    if from < 1 then from = 1 end
                    local excerpt = text:sub(from, at + #query + 80):gsub("%s+", " ")
                    hits[#hits + 1] = id .. "/" .. slug .. " — " .. title_of(text, slug) .. "\n" .. excerpt
                    if #hits >= 20 then break end
                end
            end
            if #hits >= 20 then break end
        end
        if #hits == 0 then return "ничего не найдено" end
        return table.concat(hits, "\n\n")
    end,
}

local read_tool = {
    name = "notes_read",
    description = "Читает заметку по имени page. Для длинной заметки part задаёт номер части с 1.",
    inputSchema = schema({ agent = agent_prop, page = page_prop }, { "agent", "page" }),
    call = function(args, ctx)
        local id = agent_id(args.agent)
        local slug = page_slug(args.page)
        if not id or not known_agent(ctx, id) then return nil, "unknown agent" end
        if not slug then return nil, "bad page name" end
        local text = read_page(ctx, id, slug)
        if not text then return nil, "page not found" end
        if #text > 200000 then text = A.clip(text, 200000) .. "\n..." end
        return id .. "/" .. slug .. "\n\n" .. text
    end,
}

local write_tool = {
    name = "notes_write",
    description = "Записывает страницу своего агента целиком. Чужой каталог не меняет. Текст — вся страница markdown, не фрагмент.",
    inputSchema = schema({
        agent = agent_prop,
        page = page_prop,
        text = { type = "string", description = "полный markdown страницы" },
    }, { "page", "text" }),
    call = function(args, ctx)
        local mine = agent_id(ctx.agent)
        if not mine then return nil, "ALPACA_AGENT is empty" end
        local id = mine
        if args.agent and args.agent ~= "" then
            id = agent_id(args.agent)
            if id ~= mine then return nil, "can write only " .. mine end
        end
        if not known_agent(ctx, id) then return nil, "unknown agent" end
        local slug = page_slug(args.page)
        if not slug then return nil, "bad page name" end
        local text = tostring(args.text or ""):gsub("\r\n", "\n")
        if text:gsub("%s", "") == "" then return nil, "empty page" end
        if #text > 200000 then return nil, "page is too large" end
        if text:sub(-1) ~= "\n" then text = text .. "\n" end
        local path = ctx.notes .. "/" .. id .. "/" .. slug .. ".md"
        local parent = path:match("^(.*)/[^/]+$")
        if parent then
            if package.config:sub(1, 1) == "\\" then
                os.execute("mkdir \"" .. parent:gsub("/", "\\"):gsub("\"", "\"\"") .. "\" >nul 2>&1")
            else
                os.execute("mkdir -p '" .. parent:gsub("'", "'\\''") .. "' >/dev/null 2>&1")
            end
        end
        local f = io.open(path, "wb")
        if not f then return nil, "cannot write page" end
        f:write(text)
        f:close()
        return "записано " .. id .. "/" .. slug
    end,
}

return { list_tool, search_tool, read_tool, write_tool }
