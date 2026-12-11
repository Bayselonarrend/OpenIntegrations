local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local taskFile = arg[1]
if not taskFile or not A.isfile(taskFile) then A.die("Task file not found: " .. tostring(taskFile)) end

local configDir = A.abspath(A.out .. "/cursor-config")
A.mkdirs(A.out .. "/cursor-config")
local cliConfig = [[
{
  "version": 1,
  "editor": { "vimMode": false },
  "permissions": {
    "allow": [
      "Mcp(*:*)"
    ],
    "deny": [
      "Shell(git)",
      "Shell(git.exe)",
      "Shell(gh)",
      "Shell(gh.exe)",
      "Shell(publish-addins.bat)",
      "Shell(publish-addins)",
      "Shell(publish-addins.lua)"
    ]
  }
}
]]
A.write(A.out .. "/cursor-config/cli-config.json", cliConfig)
A.mkdirs(".cursor")
A.write(".cursor/cli.json", [[{
  "permissions": {
    "allow": ["Mcp(*:*)"],
    "deny": [
      "Shell(git)",
      "Shell(git.exe)",
      "Shell(gh)",
      "Shell(gh.exe)",
      "Shell(publish-addins.bat)",
      "Shell(publish-addins)",
      "Shell(publish-addins.lua)"
    ]
  }
}
]])

local function first_file(paths)
    for _, path in ipairs(paths) do
        if path and path ~= "" and A.isfile(path) then return path end
    end
end

local home = A.windows and A.env("USERPROFILE") or A.env("HOME")
local localapp = A.env("LOCALAPPDATA")
local candidates = {
    home .. "/.local/bin/agent",
    home .. "/.local/bin/cursor-agent",
    home .. "/.cursor/bin/agent",
}
if A.windows then
    candidates = {
        localapp .. "/cursor-agent/agent.cmd",
        localapp .. "/cursor-agent/cursor-agent.cmd",
        localapp .. "/cursor-agent/agent.exe",
        home .. "/.local/bin/agent.exe",
        home .. "/.cursor/bin/agent.exe",
    }
end
local exe = first_file(candidates)
if not exe then
    local names = { "agent", "cursor-agent" }
    if A.windows then names = { "agent.cmd", "cursor-agent.cmd", "agent.exe" } end
    for _, name in ipairs(names) do
        exe = A.which(name)
        if exe then break end
    end
end
if not exe then A.die("Cursor CLI not found. Install the agent command and put it on PATH.") end

local function version_key(name)
    local y, m, d = name:match("^(%d%d%d%d)%.(%d%d?)%.(%d%d?)%-%d%d%-%d%d%-%d%d%-[0-9a-fA-F]+$")
    if not y then
        y, m, d = name:match("^(%d%d%d%d)%.(%d%d?)%.(%d%d?)-[0-9a-fA-F]+$")
    end
    if not y then return nil end
    return tonumber(y) * 10000 + tonumber(m) * 100 + tonumber(d)
end

local function version_node(dir)
    if A.isfile(dir .. "/node.exe") then return dir .. "/node.exe" end
    if A.isfile(dir .. "/node") then return dir .. "/node" end
end

local function install_root(path)
    path = path:gsub("\\", "/")
    local parent = path:match("^(.*)/versions/[^/]+/node%.exe$") or path:match("^(.*)/versions/[^/]+/node$")
    if parent and A.isdir(parent .. "/versions") then return parent end
    parent = path:match("^(.*)/[^/]+$")
    if parent and A.isdir(parent .. "/versions") then return parent end
end

local function version_bins(root)
    if not root then return {} end
    local found = {}
    for _, name in ipairs(A.listdirs(root .. "/versions")) do
        local key = version_key(name)
        local dir = root .. "/versions/" .. name
        local node = key and version_node(dir)
        if node and A.isfile(dir .. "/index.js") then
            found[#found + 1] = { key = key, name = name, node = node, index = dir .. "/index.js" }
        end
    end
    table.sort(found, function(a, b)
        if a.key ~= b.key then return a.key > b.key end
        return a.name > b.name
    end)
    return found
end

local model = ""
if A.env("ALPACA_AGENT") ~= "" then
    model = tostring(A.agent(A.env("ALPACA_AGENT")).model or "")
end
local workspace = A.cwd()
local fullTask = A.abspath(taskFile)
local prompt = "Read and follow " .. fullTask .. ". git, gh and publish-addins are forbidden, including by full path. Jenkins runs them."
local log = A.abspath(A.out .. "/cursor-cli.log")
local exitfile = A.abspath(A.out .. "/cursor-exit.txt")
local deny = A.abspath(A.root .. "/deny")
local bins = version_bins(install_root(exe))

local flags = {}
if model ~= "" then
    flags[#flags + 1] = "--model"
    flags[#flags + 1] = model
end
flags[#flags + 1] = "--print"
flags[#flags + 1] = "--force"
flags[#flags + 1] = "--trust"
flags[#flags + 1] = "--approve-mcps"
flags[#flags + 1] = "--output-format"
flags[#flags + 1] = "stream-json"
flags[#flags + 1] = "--workspace"
flags[#flags + 1] = workspace
flags[#flags + 1] = prompt

local function argv_for(index)
    local argv = {}
    local label = exe
    local versioned = false
    local bin = bins[index]
    if bin then
        argv[#argv + 1] = bin.node
        argv[#argv + 1] = bin.index
        label = bin.node .. " " .. bin.name
        versioned = true
    else
        argv[#argv + 1] = exe
    end
    for _, arg in ipairs(flags) do argv[#argv + 1] = arg end
    return argv, label, versioned
end

local function launch_env(versioned)
    local env = {
        { "NODE_USE_SYSTEM_CA", "1" },
        { "CURSOR_CONFIG_DIR", configDir },
        { "CI", "1" },
        { "GH_PROMPT_DISABLED", "1" },
        { "GH_PAGER", "" },
        { "GIT_TERMINAL_PROMPT", "0" },
    }
    if not versioned then return env end
    local cache = A.env("LOCALAPPDATA")
    if cache == "" then cache = A.env("HOME") end
    if cache ~= "" then
        env[#env + 1] = { "NODE_COMPILE_CACHE", cache:gsub("\\", "/") .. "/cursor-compile-cache" }
    end
    env[#env + 1] = { "CURSOR_INVOKED_AS", "agent" }
    return env
end

local function startup_noise(line)
    return line:find("is not recognized", 1, true) ~= nil
        or line:find("operable program or batch file", 1, true) ~= nil
        or line:find("permission_denied", 1, true) ~= nil
        or line:find("HTTP 403", 1, true) ~= nil
end

local function denied_line(line)
    return line:find("permission_denied", 1, true) ~= nil
        or line:find("HTTP 403", 1, true) ~= nil
end

local function run_once(index)
    local argv, label, versioned = argv_for(index)
    print("Cursor CLI: " .. label)
    local proc = A.spawn({
        argv = argv,
        log = log,
        exitfile = exitfile,
        path_prefix = deny,
        env = launch_env(versioned),
    })
    if not proc then A.die("Cursor CLI did not start") end

    local offset, carry = 0, ""
    local saw, noisy, resultError, denied, resultAt = false, false, false, false, nil
    local toolsOpen, didWork = 0, false
    local idleSince = os.time()

    local function note(line, complete)
        if line:find('"type"%s*:%s*"result"') then
            saw = true
            if not resultAt then resultAt = os.time() end
            if line:find('"is_error"%s*:%s*true') then resultError = true end
        end
        if not complete then return end
        if startup_noise(line) then
            if denied_line(line) then denied = true end
            return
        end
        if A.trim(line) ~= "" then noisy = true end
        if line:find('"type"%s*:%s*"tool_call"') and line:find('"subtype"%s*:%s*"started"') then
            toolsOpen = toolsOpen + 1
        end
        if line:find('"type"%s*:%s*"tool_call"') and line:find('"subtype"%s*:%s*"completed"') then
            if toolsOpen > 0 then toolsOpen = toolsOpen - 1 end
            didWork = true
        end
        if line:find('"type"%s*:%s*"assistant"') then didWork = true end
    end

    local function read_log()
        local f = io.open(log, "rb")
        if not f then return end
        f:seek("set", offset)
        local chunk = f:read("*a")
        f:close()
        if not chunk or chunk == "" then return end
        offset = offset + #chunk
        idleSince = os.time()
        carry = carry .. chunk
        while true do
            local nl = carry:find("\n", 1, true)
            if not nl then break end
            local line = carry:sub(1, nl - 1):gsub("\r$", "")
            carry = carry:sub(nl + 1)
            if line ~= "" then print(line) end
            note(line, true)
        end
        note(carry, false)
    end

    while true do
        read_log()
        if not A.alive(proc) then break end
        if saw and resultAt and (os.time() - resultAt) >= 20 then
            print("Cursor CLI finished the turn and did not exit. Stopping it.")
            A.kill(proc)
            break
        end
        if not saw and toolsOpen == 0 and didWork and (os.time() - idleSince) >= 120 then
            print("Cursor CLI sent nothing for 2 minutes after the turn. Stopping it.")
            A.kill(proc)
            saw = true
            break
        end
        A.sleep(1)
    end
    local waited = 0
    while A.alive(proc) and waited < 15 do
        A.sleep(1)
        waited = waited + 1
    end
    A.sleep(1)
    read_log()
    local code = A.finish(proc)
    if A.trim(carry) ~= "" then
        local tail = carry:gsub("\r$", "")
        print(tail)
        note(tail, true)
    end
    return saw, noisy, resultError, denied, code
end

local function finish_turn(saw, resultError)
    if not saw then return false end
    if resultError then os.exit(1) end
    os.exit(0)
end

local index = bins[1] and 1 or 0
local saw, noisy, resultError, denied, code = run_once(index)
if finish_turn(saw, resultError) then return end
code = code or 1

local function retryable()
    return (not noisy) and (not saw) and (code == 1073741845 or code == 1)
end

local retries = 0
local retryLimit = denied and 3 or 1
while retryable() and retries < retryLimit do
    retries = retries + 1
    local nextIndex = index
    if denied then
        print("Cursor CLI retry after permission_denied: " .. tostring(retries))
        A.sleep(20)
    elseif code == 1073741845 and bins[2] then
        nextIndex = 2
        print("Cursor CLI retry: previous version " .. bins[2].name)
    else
        print("Cursor CLI retry: same command")
    end
    saw, noisy, resultError, denied, code = run_once(nextIndex)
    if finish_turn(saw, resultError) then return end
    code = code or 1
    index = nextIndex
    if denied then retryLimit = 3 end
end
print("Cursor CLI exit: " .. tostring(code))
os.exit(code)
