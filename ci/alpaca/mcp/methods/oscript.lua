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

-- The server answers one request at a time, and the MCP client of T3 Code drops
-- a request after 60 s. A conversion, an opm build or a test runs longer: the
-- call lost its answer, and every later call waited behind it up to the same
-- timeout, test_job included (AlpacaWork #131, #132). A long command is a job:
-- the call waits up to WAIT seconds, then answers "running"; the same tool called
-- again keeps waiting. The job lives in this server process; the pid file of a
-- step lets a restarted server adopt a run that is still going.
local WAIT = 30
local RUNNING = "Команда идёт дольше таймаута MCP: ответ возвращён сейчас, запуск продолжается в фоне."
    .. " Повтори тот же вызов с теми же аргументами, чтобы дождаться результата."
local job = nil

local function step(name, tag, cwd, argv, limit)
    return {
        name = name,
        tag = tag,
        cwd = cwd,
        argv = argv,
        limit = limit,
        log = A.out .. "/" .. tag .. ".log",
        exitfile = A.out .. "/" .. tag .. ".exit",
    }
end

local function adopt(steps)
    for index, item in ipairs(steps) do
        local pid = tonumber(A.trim(A.read(item.exitfile .. ".pid") or ""))
        if pid and not A.isfile(item.exitfile) and A.alive(pid) then
            return index, { pid = pid, exitfile = item.exitfile }
        end
    end
    return nil
end

local function finish(item, proc)
    local code = A.finish(proc)
    os.remove(item.exitfile .. ".pid")
    return code
end

-- Runs the steps of the job until the budget is over. Returns the report of the
-- last finished step, or nil while the job is still running.
local function advance(budget)
    local deadline = os.time() + budget
    local ran = false
    while true do
        local item = job.steps[job.index]
        if not job.proc then
            if not item then
                local text = job.report
                job = nil
                return text
            end
            -- A step that ended at the budget edge does not start the next one.
            if ran and os.time() >= deadline then return nil end
            job.proc = A.spawn({ argv = item.argv, log = item.log, exitfile = item.exitfile, cwd = item.cwd, tag = item.tag })
            if not job.proc then
                job = nil
                return "exit 1\ncould not start " .. table.concat(item.argv, " ")
            end
            job.at = os.time()
        end
        while A.alive(job.proc) do
            if os.time() - job.at >= item.limit then
                A.kill(job.proc)
                A.finish(job.proc)
                os.remove(item.exitfile .. ".pid")
                job = nil
                return report(124, A.read(item.log), true)
            end
            if os.time() >= deadline then return nil end
            A.sleep(2)
        end
        ran = true
        local code = finish(item, job.proc) or 1
        job.proc = nil
        job.report = report(code, A.read(item.log), false)
        if code ~= 0 then
            local text = job.report
            job = nil
            return text
        end
        if item.after then item.after() end
        job.index = job.index + 1
    end
end

local function run_job(key, steps)
    local other = nil
    if job and job.key ~= key then
        -- One run at a time: the server is single-threaded. The running one is
        -- waited for and its result is returned; the new key starts on the next call.
        other = job.key
    elseif not job then
        local index, proc = adopt(steps)
        job = { key = key, steps = steps, index = index or 1, proc = proc, at = os.time() }
    end
    local text = advance(WAIT)
    if text then
        if other then
            return text .. "\n\nЭто результат запуска, который уже шёл (" .. other .. "). Повтори вызов, чтобы начать " .. key .. "."
        end
        return text
    end
    local item = job.steps[job.index]
    return "running: " .. job.key .. ", шаг " .. item.name .. ", " .. tostring(os.time() - (job.at or os.time()))
        .. " с. " .. RUNNING
end

local function hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 2147483647 end
    return h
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
    description = "Переписывает русское зеркало src/ru/OInt из русской BSL. Запускает ci/os/ConvertRu.os: тот же ConversionMethods, без английского зеркала, документации, CLI и остальной сборки. Зеркало в коммит не попадает. Конверсия может идти дольше таймаута MCP: тогда вызов отвечает running, повтори его, чтобы дождаться результата.",
    inputSchema = schema({}),
    call = function()
        local repo = repo_root()
        return run_job("convert_ru_os", { step("ConvertRu", "convert-ru", repo, { "oscript", "ci/os/ConvertRu.os" }, 600) })
    end,
}

local run_tool = {
    name = "run_os",
    agents = runners,
    description = "Запускает oscript из корня репозитория. Либо path — файл .os внутри репозитория, либо code — текст сценария. Это не сборка и не тест Jenkins. Сценарий может идти дольше таймаута MCP: тогда вызов отвечает running, повтори его, чтобы дождаться результата.",
    inputSchema = schema({
        path = { type = "string", description = "путь к .os от корня репозитория, например ci/os/ConvertRu.os" },
        code = { type = "string", description = "текст сценария OneScript, если файла нет" },
    }),
    call = function(args)
        local repo = repo_root()
        local code = tostring(args.code or "")
        local path = tostring(args.path or "")
        local script
        local key
        if code:gsub("%s", "") ~= "" then
            if #code > 20000 then return nil, "code is too large" end
            A.mkdirs(A.out)
            script = A.out .. "/snippet.os"
            A.write(script, code)
            key = "run_os code " .. tostring(hash(code))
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
            key = "run_os " .. path
        end
        return run_job(key, { step("oscript", "run-os", repo, { "oscript", script }, 180) })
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
    description = "Ставит пакет oint из src/ru/OInt через opm build и opm install, затем запускает один тест за вызов: 1testrunner -run \"./src/ru/OInt/tests/...\" \"ИмяТеста\", как задание OneScript в Jenkins. Одно имя за раз — это формат 1testrunner, не лимит сессии. Вызывай снова для любого другого теста и после правки, пока нужные тесты не пройдут. Сначала вызови convert_ru_os, если менялась русская BSL. data.sqlite задание уже расшифровало в корень репозитория, как прогон тестов. Стенд этот метод не поднимает. Сборка пакета и тест могут идти дольше таймаута MCP: тогда вызов отвечает running, повтори его с теми же аргументами, пока не придёт результат.",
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
        local steps = {}
        if stamp ~= installed_stamp then
            local ospx = "oint-" .. ver .. ".ospx"
            steps[#steps + 1] = step("opm build", "opm-build", repo .. "/src/ru/OInt", { "opm", "build" }, 300)
            local install = step("opm install", "opm-install", repo .. "/src/ru/OInt", { "opm", "install", ospx }, 300)
            install.after = function()
                os.remove(repo .. "/src/ru/OInt/" .. ospx)
                installed_stamp = stamp
            end
            steps[#steps + 1] = install
        end
        steps[#steps + 1] = step("1testrunner", "testrunner", repo, { "1testrunner", "-run", module, name }, 1500)
        return run_job("run_test " .. module .. " " .. name, steps)
    end,
}

return { convert_tool, run_tool, test_tool }
