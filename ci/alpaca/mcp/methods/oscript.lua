-- Fast OneScript checks for Vitaly and Polina. The full BigFloppa build stays on Jenkins.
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

local runners = { "vitaly", "polina" }

local function repo_root()
    return A.norm(A.abspath(A.root .. "/../.."))
end

local function report(code, log, timed_out)
    local body = A.tail(log or "", 120)
    local head = "exit " .. tostring(code or 1)
    if timed_out then head = head .. " timeout" end
    if body == "" then return head end
    return head .. "\n" .. body
end

local function run_cmd(cwd, argv, seconds, tag)
    A.mkdirs(A.out)
    local log = A.out .. "/" .. tag .. ".log"
    local exitfile = A.out .. "/" .. tag .. ".exit"
    local proc = A.spawn({
        argv = argv,
        log = log,
        exitfile = exitfile,
        cwd = cwd,
        tag = tag,
    })
    if not proc then return nil, "could not start " .. table.concat(argv, " ") end
    local deadline = os.time() + seconds
    local timed = false
    while A.alive(proc) do
        if os.time() >= deadline then
            timed = true
            A.kill(proc)
            break
        end
        A.sleep(2)
    end
    local code = A.finish(proc)
    if not code then
        if timed then code = 124 else code = 1 end
    end
    return report(code, A.read(log), timed)
end

local function package_version(repo)
    local text = A.read(repo .. "/src/ru/OInt/packagedef") or ""
    return text:match('Версия%("([0-9]+%.[0-9]+%.[0-9]+)"%)')
end

local function module_path(value)
    local rel = tostring(value or ""):gsub("\\", "/"):gsub("^%./", "")
    if rel:find("%.%.", 1, true) then return nil end
    if not rel:match("^src/ru/OInt/tests/.+%.os$") then return nil end
    return "./" .. rel
end

local function test_name(value)
    local name = tostring(value or "")
    if #name < 1 or #name > 120 then return nil end
    if name:find("[%c\"'\\]") then return nil end
    if name:find("%.%.", 1, true) then return nil end
    return name
end

local convert_tool = {
    name = "convert_ru_os",
    agents = runners,
    description = "Переписывает русское зеркало src/ru/OInt из русской BSL. Запускает ci/os/ConvertRu.os: тот же ConversionMethods, без английского зеркала, документации, CLI и остальной сборки. Зеркало в коммит не попадает.",
    inputSchema = schema({}),
    call = function()
        local repo = repo_root()
        return run_cmd(repo, { "oscript", "ci/os/ConvertRu.os" }, 600, "convert-ru")
    end,
}

local run_tool = {
    name = "run_os",
    agents = runners,
    description = "Запускает oscript из корня репозитория. Либо path — файл .os внутри репозитория, либо code — текст сценария. Это не сборка и не тест Jenkins.",
    inputSchema = schema({
        path = { type = "string", description = "путь к .os от корня репозитория, например ci/os/ConvertRu.os" },
        code = { type = "string", description = "текст сценария OneScript, если файла нет" },
    }),
    call = function(args)
        local repo = repo_root()
        local code = tostring(args.code or "")
        local path = tostring(args.path or "")
        local script
        if code:gsub("%s", "") ~= "" then
            if #code > 20000 then return nil, "code is too large" end
            A.mkdirs(A.out)
            script = A.out .. "/snippet.os"
            A.write(script, code)
        else
            path = path:gsub("\\", "/"):gsub("^%./", "")
            if path == "" or path:find("%.%.", 1, true) or not path:match("%.os$") then
                return nil, "path must be a .os file inside the repository"
            end
            if path:match("^%a:/") or path:sub(1, 1) == "/" then
                return nil, "path must be relative"
            end
            local full = A.norm(repo .. "/" .. path)
            local root = repo
            if root:sub(-1) ~= "/" then root = root .. "/" end
            if full:sub(1, #root) ~= root then return nil, "path is outside the repository" end
            if not A.isfile(full) then return nil, "file not found: " .. path end
            script = path
        end
        return run_cmd(repo, { "oscript", script }, 180, "run-os")
    end,
}

local installed_stamp = nil

local function package_stamp(repo)
    local acc = 0
    local files = A.listfiles(repo .. "/src/ru/OInt")
    table.sort(files)
    for _, file in ipairs(files) do
        local norm = file:gsub("\\", "/")
        if not norm:find("/tests/", 1, true) and not norm:match("%.ospx$") then
            local data = A.read(file) or ""
            acc = (acc * 33 + #norm) % 2147483647
            for i = 1, #data do
                acc = (acc * 33 + data:byte(i)) % 2147483647
            end
        end
    end
    return acc
end

local test_tool = {
    name = "run_test",
    agents = runners,
    description = "Ставит пакет oint из src/ru/OInt через opm build и opm install, затем запускает один тест за вызов: 1testrunner -run \"./src/ru/OInt/tests/...\" \"ИмяТеста\", как задание OneScript в Jenkins. Одно имя за раз — это формат 1testrunner, не лимит сессии. Вызывай снова для любого другого теста и после правки, пока нужные тесты не пройдут. Сначала вызови convert_ru_os, если менялась русская BSL. data.sqlite задание уже расшифровало в корень репозитория, как прогон тестов. Стенд этот метод не поднимает.",
    inputSchema = schema({
        module = { type = "string", description = "модуль теста, src/ru/OInt/tests/Modules/OPIt_FTP.os" },
        test = { type = "string", description = "имя запускаемого теста, например FT_РаботаСФайлами" },
    }, { "module", "test" }),
    call = function(args)
        local repo = repo_root()
        local module = module_path(args.module)
        if not module then return nil, "module must be src/ru/OInt/tests/*.os" end
        local name = test_name(args.test)
        if not name then return nil, "bad test name" end
        local ver = package_version(repo)
        if not ver then return nil, "packagedef has no version" end
        local stamp = package_stamp(repo)
        if stamp ~= installed_stamp then
            local built = run_cmd(repo .. "/src/ru/OInt", { "opm", "build" }, 300, "opm-build")
            if not built then return nil, "opm build did not start" end
            if not built:match("^exit 0\n") and built ~= "exit 0" then return built end
            local ospx = "oint-" .. ver .. ".ospx"
            local installed = run_cmd(repo .. "/src/ru/OInt", { "opm", "install", ospx }, 300, "opm-install")
            os.remove(repo .. "/src/ru/OInt/" .. ospx)
            if not installed then return nil, "opm install did not start" end
            if not installed:match("^exit 0\n") and installed ~= "exit 0" then return installed end
            installed_stamp = stamp
        end
        return run_cmd(repo, { "1testrunner", "-run", module, name }, 1500, "testrunner")
    end,
}

return { convert_tool, run_tool, test_tool }
