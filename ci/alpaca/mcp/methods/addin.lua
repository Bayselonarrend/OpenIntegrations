-- One add-in build for Vitaly. Same release.bat as the GitLab CI job, without publishing the branch.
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

local function repo_root()
    return A.norm(A.abspath(A.root .. "/../.."))
end

local function component_name(value)
    local name = tostring(value or "")
    if not name:match("^[%w][%w_-]*$") or #name > 40 then return nil end
    if name == "commons" or name == "special" then return nil end
    return name
end

local function short_root(repo)
    local link = "C:\\Temp\\j\\alpaca-addins"
    A.mkdirs("C:\\Temp\\j")
    A.exec("rmdir " .. A.quote(link) .. " >nul 2>&1")
    local code = A.exec("mklink /J " .. A.quote(link) .. " " .. A.quote(repo))
    if code ~= 0 then return nil end
    return link
end

local function run_release(repo, name)
    A.mkdirs(A.out)
    local log = A.abspath(A.out .. "/release-" .. name .. ".log")
    local exitfile = A.out .. "/release-" .. name .. ".exit"
    local root = short_root(repo)
    if not root then return nil, "short path for release.bat was not created" end
    local bat = root .. "\\src\\addins\\" .. name
    local command = "pushd " .. A.quote(bat) .. " && call release.bat > " .. A.quote(log:gsub("/", "\\")) .. " 2>&1"
    local proc = A.spawn({
        argv = { "cmd", "/d", "/c", command },
        log = A.out .. "/release-" .. name .. ".cmd.log",
        exitfile = exitfile,
        cwd = repo,
        tag = "release-" .. name,
    })
    if not proc then return nil, "could not start release.bat" end
    local deadline = os.time() + 3600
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
    if not code then code = timed and 124 or 1 end
    local body = A.tail(A.read(log) or "", 40)
    local head = "exit " .. tostring(code)
    if timed then head = head .. " timeout" end
    if body == "" then return head end
    return head .. "\n" .. body
end

local tool = {
    name = "build_addin",
    agents = { "vitaly" },
    description = "Собирает одну компоненту через её release.bat, как задание перед публикацией. Кладёт zip в src/ru/OInt/addins, src/en/OInt/addins и в оба Template.addin. Ветку компонент не публикует и publish-addins не вызывает. Имя — каталог в src/addins, например ftp. После сборки run_test видит этот zip. Чужие zip не трогает.",
    inputSchema = schema({
        name = { type = "string", description = "каталог компоненты в src/addins, например ftp" },
    }, { "name" }),
    call = function(args)
        if not A.windows then return nil, "release.bat runs on Windows" end
        local name = component_name(args.name)
        if not name then return nil, "bad add-in name" end
        local repo = repo_root()
        local bat = repo .. "/src/addins/" .. name .. "/release.bat"
        if not A.isfile(bat) then return nil, "release.bat not found: src/addins/" .. name end
        local result = run_release(repo, name)
        if not result then return nil, "release.bat did not start" end
        if not result:match("^exit 0\n") and result ~= "exit 0" then return result end
        return result .. "\nzip: src/ru/OInt/addins, src/en/OInt/addins, Template.addin ru/en"
    end,
}

return tool
