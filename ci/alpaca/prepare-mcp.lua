local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local T = dofile(dir .. "/lib/t3.lua")(A)
local json = A.json

local function node(t, name)
    if type(t) ~= "table" or t == A.json.null then return nil end
    local value = t[name]
    if value == A.json.null then return nil end
    return value
end

local function mcp_block(config)
    return node(node(node(node(config, "ai"), "value"), "mcp"), "value")
end

local function git_show(spec)
    local text, code = A.capture({ "git", "show", spec })
    if code ~= 0 or text == "" then return nil end
    return text
end

local function url_name(url)
    return url:gsub("%?.*$", ""):gsub("#.*$", ""):match("([^/]+)$")
end

local root = A.cwd()
local rootUrl = root:gsub("\\", "/")
local config = nil
local configPath = "ci/config_global.json"
if A.isfile(configPath) then
    config = A.decode(A.read(configPath), configPath)
end
local mcp = mcp_block(config)
if not mcp then
    local mainConfig = git_show("origin/main:ci/config_global.json")
    if mainConfig then
        config = A.decode(mainConfig, "origin/main:ci/config_global.json")
        mcp = mcp_block(config)
    end
    if not mcp then
        print("MCP settings are absent, skip")
        os.exit(0)
    end
    print("MCP settings taken from origin/main")
end

if A.env("ALPACA_AGENT") == "" then A.die("ALPACA_AGENT is empty") end
local agent = A.agent(A.env("ALPACA_AGENT"))
local agentMcp = A.root .. "/agents/" .. agent.id .. "/mcp.json"
if not A.isfile(agentMcp) then A.die("agent mcp.json not found: " .. agentMcp) end
local declared = A.decode(A.read(agentMcp), "mcp.json")
local servers = {}
local mode = A.trim(A.read(A.out .. "/mode.txt") or "")
for name, server in pairs(type(declared.mcpServers) == "table" and declared.mcpServers or {}) do
    if mode ~= "pick-tests" or name == "alpaca" then
        servers[#servers + 1] = { name = name, server = server }
    end
end
table.sort(servers, function(a, b) return a.name < b.name end)

local cacheRel = tostring(node(node(mcp, "cachePath"), "value") or "")
if cacheRel == "" then cacheRel = "./.agents/mcp/cache" end
local cacheDir = cacheRel:gsub("\\", "/"):gsub("^%./", "")
if cacheDir:sub(1, 1) ~= "/" and not cacheDir:match("^%a:") then
    cacheDir = rootUrl .. "/" .. cacheDir
end
cacheDir = A.norm(cacheDir)
local downloads = node(node(mcp, "downloads"), "value")
if type(downloads) ~= "table" or downloads == A.json.null then downloads = {} end
-- Skip heavyweight downloads when the selected profile does not use them.
local required={}
for _,entry in ipairs(servers) do
    for _,value in ipairs(entry.server.args or {}) do
        if type(value)=="string" then required[url_name(value) or ""]=true end
    end
end
-- Agent jobs clone into a fresh directory. Only reuse a runner copy whose
-- digest matches the published release, never unverified cross-job files.
local function restore(name,dest)
    local builds=A.env("CI_BUILDS_DIR")
    if builds=="" or name~="mcp-bsl-context-0.3.2.jar" then return end
    local shared=A.norm(builds.."/opi-mcp-cache/"..name)
    if not A.isfile(shared) then return end
    local part=dest..".restore"
    A.write(part,assert(A.read(shared)))
    local hash,code=A.capture(A.windows and {"certutil","-hashfile",part,"SHA256"} or {"sha256sum",part})
    if code==0 and hash:lower():find("5c73a00077d051300384d51cbc8d43d36948348b59afcaa0dc1ccd1b94ef371e",1,true) then
        assert(os.rename(part,dest))
        print("Verified MCP runner cache: "..name)
    else
        os.remove(part)
    end
end
for _, url in ipairs(downloads) do
    if type(url) == "string" and url ~= "" and required[url_name(url)] then
        local name = url_name(url)
        if not name or name == "" then A.die("URL has no file name: " .. url) end
        local dest = cacheDir .. "/" .. name
        if not A.isfile(dest) then restore(name,dest) end
        if A.isfile(dest) and (A.filesize(dest) or 0) > 0 then
            print("MCP file present: " .. dest)
        else
            local parent = dest:match("^(.*)/[^/]+$")
            if parent then A.mkdirs(parent) end
            local part = dest .. ".part"
            os.remove(part)
            print("Downloading " .. url)
            local code = A.run({
                "curl", "-fsSL", "--retry", "2", "--max-time", "300", "-o", part, url,
            })
            if code ~= 0 or not A.isfile(part) or (A.filesize(part) or 0) == 0 then
                A.die("Empty download: " .. url)
            end
            os.remove(dest)
            if not os.rename(part, dest) then A.die("Could not save " .. dest) end
            print("MCP file saved: " .. dest)
        end
    end
end

-- T3 Code starts the MCP servers of a thread. ci/alpaca/agents/<id>/mcp.json says which
-- ones; here they are saved for the project of this workspace, with workspace paths
-- and commands resolved on this agent.
local function fill(text)
    return (text:gsub("%${workspaceFolder}", function() return rootUrl end))
end

local platformConfig = config
local mainPlatform = git_show("origin/main:ci/config_global.json")
if mainPlatform then
    platformConfig = A.decode(mainPlatform, "origin/main:ci/config_global.json")
end
local platformPath = nil
local exe = node(node(node(platformConfig, "local"), "onecConfig"), "value")
if type(exe) == "string" and exe ~= "" then
    platformPath = exe:gsub("\\", "/"):match("^(.*)/bin/[^/]+$")
end

local function absolute(command)
    if command:match("^%a:[/\\]") or command:sub(1, 1) == "/" then return command end
    local found = A.which(command)
    if not found then A.die("MCP command not found on PATH: " .. command) end
    return found:gsub("\\", "/")
end

-- The saved form of a server is the one T3 Code itself writes to settings.json.
local checking = arg[1]=="--check"
local project = not checking and T.project(root, "Alpaca " .. agent.id)
local saved = {}
local environment = T.environment_servers()
for _, entry in ipairs(servers) do
    local server = entry.server
    local transport = {}
    if server.environment == true then
        if not environment[entry.name] then A.die("Missing T3 environment MCP: " .. entry.name) end
        saved[entry.name] = { enabled = true }
    else
        transport.type = "stdio"
        transport.command = absolute(tostring(server.command))
        local args = {}
        for i, value in ipairs(type(server.args) == "table" and server.args or {}) do
            args[i] = fill(tostring(value))
        end
        if platformPath then
            for i = 1, #args - 1 do
                if args[i] == "--platform-path" then args[i + 1] = platformPath end
            end
        end
        transport.args = json.array(args)
        saved[entry.name] = { enabled = true, transport = transport }
    end
end
if checking then print("Verified MCP configuration for "..agent.id); os.exit(0) end
-- Release can switch from Ksenia to Nikita in the same project.
for _, name in ipairs(T.project_servers(project)) do
    if not saved[name] then saved[name] = false end
end
for name in pairs(environment) do
    if not saved[name] then saved[name] = { enabled = false } end
end
-- The agent works in the checkout of the job, never in a worktree of T3 Code.
T.override(project, saved, "local")
os.exit(0)
