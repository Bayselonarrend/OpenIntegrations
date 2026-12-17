-- Read-only git history. The session PATH starts with ci/alpaca/deny, so this file
-- calls the real git binary and never checkout, commit, reset, or push.
local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then src = src:sub(2) end
src = src:gsub("\\", "/")
local here = src:match("^(.*)/[^/]+$") or "."
local A = dofile(here .. "/../../lib/alpaca.lua")
local json = A.json

local git_bin = nil
local deepened = false
local max_bytes = 512000

local function schema(props, required)
    local out = {
        type = "object",
        properties = props,
        additionalProperties = false,
    }
    if required then out.required = json.array(required) end
    return out
end

local function repo_root()
    return A.norm(A.abspath(A.root .. "/../.."))
end

local function real_git()
    if git_bin then return git_bin end
    local sep = A.windows and ";" or ":"
    local deny = A.norm(A.abspath(A.root .. "/deny")):lower()
    local path = A.session("PATH") ~= "" and A.session("PATH") or A.env("PATH")
    local rest = path .. sep
    local from = 1
    while from <= #rest do
        local to = rest:find(sep, from, true)
        local dir = rest:sub(from, to - 1)
        from = to + #sep
        if dir ~= "" and A.norm(dir):lower() ~= deny then
            local exe = A.windows and (A.norm(dir) .. "/git.exe") or (A.norm(dir) .. "/git")
            if A.isfile(exe) then
                git_bin = exe
                return exe
            end
        end
    end
    return nil
end

local function capture(argv)
    local path = A.temp("gitread")
    local code = A.exec(A.argv(argv) .. " > " .. A.quote(path) .. " 2>&1")
    local text = A.read(path) or ""
    os.remove(path)
    return text, code
end

local function mask(text)
    local rows = {}
    text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        rows[#rows + 1] = line
            :gsub("([Pp]assword%s*[:=]%s*)(%S+)", "%1***")
            :gsub("([Ss]ecret%s*[:=]%s*)(%S+)", "%1***")
            :gsub("([Tt]oken%s*[:=]%s*)(%S+)", "%1***")
            :gsub("([Aa]uthorization%s*[:=]%s*)(%S+)", "%1***")
            :gsub("(Bearer%s+)(%S+)", "%1***")
    end
    local hidden = A.redact(table.concat(rows, "\n"))
    return hidden
end

local function clip(text)
    text = mask(text)
    if #text <= max_bytes then return text end
    return A.clip(text, max_bytes) .. "\n...\n"
end

local function git(repo, args)
    local exe = real_git()
    if not exe then return nil, "git не найден" end
    local argv = {
        exe,
        "-c", "core.quotepath=false",
        "-c", "i18n.logOutputEncoding=utf-8",
        "-c", "color.ui=false",
        "--no-pager",
        "-C", repo,
    }
    for i = 1, #args do argv[#argv + 1] = args[i] end
    local text, code = capture(argv)
    if text:find("\0", 1, true) then return nil, code, true end
    return text, code, false
end

local function ensure_history(repo)
    if deepened then return end
    deepened = true
    local text, code = git(repo, { "rev-parse", "--is-shallow-repository" })
    if code ~= 0 or A.trim(text or "") ~= "true" then return end
    local exe = real_git()
    if not exe then return end
    local function deepen()
        return capture({
            exe,
            "--no-pager",
            "-C", repo,
            "fetch",
            "--depth=200",
            "--quiet",
            "origin",
        })
    end
    A.clear_shallow_lock(repo)
    local _, fetchCode = deepen()
    if fetchCode ~= 0 and A.clear_shallow_lock(repo) then
        deepen()
    end
end

local function rev_ok(value, default)
    if value == nil or value == "" then return default end
    local s = tostring(value)
    if #s > 160 or s:sub(1, 1) == "-" then return nil end
    if s:find("..", 1, true) or s:find(":", 1, true) then return nil end
    if s:find("[%c%s\"'`;&|$<>\\%*%?%[%]!]") then return nil end
    if not s:match("^[%w%._/~%^@{}%-]+$") then return nil end
    return s
end

local function path_ok(value)
    if value == nil or value == "" then return "" end
    local p = tostring(value):gsub("\\", "/"):gsub("^%./", ""):gsub("/+$", "")
    if p == "" then return "" end
    if #p > 300 or p:sub(1, 1) == "/" or p:match("^%a:") or p:sub(1, 1) == "-" then return nil end
    if p:find("..", 1, true) or p:find(":", 1, true) then return nil end
    if p == ".git" or p:find("^%.git/") or p:find("/%.git/") or p:find("/%.git$") then return nil end
    if p:find("[%c\"'`;&|$<>]") then return nil end
    return p
end

local function count_of(value, default, max)
    if value == nil or value == "" then return default end
    local n = tonumber(value)
    if not n then return nil end
    n = math.floor(n)
    if n < 1 then return nil end
    if n > max then n = max end
    return n
end

local function finish(text, code, binary, empty)
    if binary then return nil, "файл бинарный, текст не показан" end
    if not text then return nil, tostring(code or "git error") end
    if code ~= 0 then return nil, clip(A.trim(text)) end
    text = clip(text)
    if A.trim(text) == "" then return empty end
    return text
end

local rev_prop = {
    type = "string",
    description = "ревизия: HEAD, origin/main, хеш или HEAD~2. По умолчанию HEAD",
}
local path_prop = {
    type = "string",
    description = "путь внутри репозитория. Без него смотрится весь репозиторий",
}

local log_tool = {
    name = "git_log",
    description = "Читает историю коммитов. Вызывай, когда просят посмотреть, как было раньше: сначала этот список, затем git_file или git_diff. Ветку не переключает и коммит не создаёт.",
    inputSchema = schema({
        path = path_prop,
        rev = rev_prop,
        limit = { type = "number", description = "сколько коммитов вернуть, от 1 до 40. По умолчанию 20" },
    }),
    call = function(args)
        local repo = repo_root()
        local rev = rev_ok(args.rev, "HEAD")
        local path = path_ok(args.path)
        local limit = count_of(args.limit, 20, 40)
        if not rev then return nil, "плохая ревизия" end
        if path == nil then return nil, "плохой путь" end
        if not limit then return nil, "плохой limit" end
        ensure_history(repo)
        local argv = {
            "log",
            "-n", tostring(limit),
            "--date=short",
            "--pretty=format:%h%x09%ad%x09%s",
        }
        if path ~= "" then argv[#argv + 1] = "--follow" end
        argv[#argv + 1] = rev
        if path ~= "" then
            argv[#argv + 1] = "--"
            argv[#argv + 1] = path
        end
        local text, code, binary = git(repo, argv)
        return finish(text, code, binary, "коммитов нет")
    end,
}

local file_tool = {
    name = "git_file",
    description = "Читает текст файла на ревизии. Для «как было раньше» передай rev из git_log или origin/main. Рабочую копию и ветку не меняет.",
    inputSchema = schema({
        path = path_prop,
        rev = rev_prop,
    }, { "path" }),
    call = function(args)
        local repo = repo_root()
        local rev = rev_ok(args.rev, "HEAD")
        local path = path_ok(args.path)
        if not rev then return nil, "плохая ревизия" end
        if path == nil then return nil, "плохой путь" end
        if path == "" then return nil, "нужен путь" end
        ensure_history(repo)
        local text, code, binary = git(repo, { "show", "--no-ext-diff", "--no-textconv", rev .. ":" .. path })
        local body, err = finish(text, code, binary, "файл пустой")
        if not body then return nil, err end
        return rev .. " " .. path .. "\n\n" .. body
    end,
}

local diff_tool = {
    name = "git_diff",
    description = "Показывает разницу между двумя ревизиями. Без path возвращает только stat. С path — текст diff. Ничего в репозитории не записывает.",
    inputSchema = schema({
        path = path_prop,
        before = {
            type = "string",
            description = "старая ревизия. По умолчанию родитель after",
        },
        after = {
            type = "string",
            description = "новая ревизия. По умолчанию HEAD",
        },
    }),
    call = function(args)
        local repo = repo_root()
        local after = rev_ok(args.after, "HEAD")
        local path = path_ok(args.path)
        if not after then return nil, "плохая ревизия" end
        if path == nil then return nil, "плохой путь" end
        local before
        if args.before == nil or args.before == "" then
            before = after .. "^"
            if not rev_ok(before, nil) then return nil, "плохая ревизия" end
        else
            before = rev_ok(args.before, nil)
            if not before then return nil, "плохая ревизия" end
        end
        ensure_history(repo)
        local argv = { "diff", "--find-renames", "--no-ext-diff", "--no-textconv" }
        if path == "" then argv[#argv + 1] = "--stat" end
        argv[#argv + 1] = before
        argv[#argv + 1] = after
        if path ~= "" then
            argv[#argv + 1] = "--"
            argv[#argv + 1] = path
        end
        local text, code, binary = git(repo, argv)
        return finish(text, code, binary, "разницы нет")
    end,
}

return { log_tool, file_tool, diff_tool }
