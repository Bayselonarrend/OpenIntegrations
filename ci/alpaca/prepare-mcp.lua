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
for name, server in pairs(type(declared.mcpServers) == "table" and declared.mcpServers or {}) do
    servers[#servers + 1] = { name = name, server = server }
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
for _, url in ipairs(downloads) do
    if type(url) == "string" and url ~= "" then
        local name = url_name(url)
        if not name or name == "" then A.die("URL has no file name: " .. url) end
        local dest = cacheDir .. "/" .. name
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
-- and commands resolved on this agent. The Jenkins token is not stored in the repository.
local function basic_token(user, token)
    local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local data = user .. ":" .. token
    local out = {}
    local i = 1
    while i <= #data do
        local b1 = data:byte(i)
        local b2 = (i + 1 <= #data) and data:byte(i + 1) or nil
        local b3 = (i + 2 <= #data) and data:byte(i + 2) or nil
        local n = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
        local c1 = math.floor(n / 262144) % 64
        local c2 = math.floor(n / 4096) % 64
        local c3 = math.floor(n / 64) % 64
        local c4 = n % 64
        out[#out + 1] = chars:sub(c1 + 1, c1 + 1) .. chars:sub(c2 + 1, c2 + 1)
        if not b2 then
            out[#out + 1] = "=="
        elseif not b3 then
            out[#out + 1] = chars:sub(c3 + 1, c3 + 1) .. "="
        else
            out[#out + 1] = chars:sub(c3 + 1, c3 + 1) .. chars:sub(c4 + 1, c4 + 1)
        end
        i = i + 3
    end
    return table.concat(out)
end

local jenkinsBasic = nil
local function jenkins_basic()
    if jenkinsBasic then return jenkinsBasic end
    local basic = A.env("JENKINS_MCP_BASIC")
    if basic == "" then
        local user = A.env("JENKINS_MCP_USER")
        local token = A.env("JENKINS_MCP_TOKEN")
        if user == "" or token == "" then A.die("Jenkins MCP credential is empty") end
        basic = basic_token(user, token)
    end
    local remembered = { basic }
    local password = A.env("JENKINS_MCP_TOKEN")
    if #password >= 8 then remembered[#remembered + 1] = password end
    A.write(A.out .. "/jenkins-mcp.scrub", table.concat(remembered, "\n") .. "\n")
    jenkinsBasic = basic
    return basic
end

local function fill(text)
    local value = text:gsub("%${workspaceFolder}", rootUrl)
    if value:find("${JENKINS_MCP_BASIC}", 1, true) then
        value = value:gsub("${JENKINS_MCP_BASIC}", jenkins_basic())
    end
    return value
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
local project = T.project(root, "Alpaca " .. agent.id)
local saved = {}
-- Cline takes MCP servers only from its own file, not from the ACP session: T3 Code
-- filters HTTP by the transports the agent advertises, and Cline advertises none.
-- The same set is therefore written twice: for T3 Code and for Cline.
local cline = {}
-- An HTTP server the environment already gives (jenkins with its stored token) is only
-- switched on for the project. A project record that carried its own transport with a
-- header next to that namesake was gone from T3 Code by the session start: the agent
-- ran without any of its MCP tools (AlpacaPipelines 115-117).
local environment = T.environment_servers()
for _, entry in ipairs(servers) do
    local server = entry.server
    local transport = {}
    if type(server.url) == "string" then
        transport.type = "http"
        transport.url = fill(server.url)
        transport.headers = {}
        for name, value in pairs(type(server.headers) == "table" and server.headers or {}) do
            transport.headers[name] = fill(tostring(value))
            local basic = transport.headers[name]:match("Basic ([A-Za-z0-9+/=]+)")
            if basic then
                local remembered = { basic }
                if #basic >= 8 then remembered[#remembered + 1] = A.env("JENKINS_MCP_TOKEN") end
                A.write(A.out .. "/jenkins-mcp.scrub", table.concat(remembered, "\n") .. "\n")
            end
        end
        cline[entry.name] = {
            transport = { type = "streamableHttp", url = transport.url, headers = transport.headers },
        }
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
        cline[entry.name] = {
            transport = { type = "stdio", command = transport.command, args = json.array(args) },
        }
    end
    if type(server.url) == "string" and environment[entry.name] ~= nil then
        saved[entry.name] = { enabled = true }
        print("MCP server switched on for project " .. project .. ": " .. entry.name .. " (environment server)")
    else
        saved[entry.name] = { enabled = true, transport = transport }
        print("MCP server saved for project " .. project .. ": " .. entry.name)
    end
end
-- T3 Code gets project overrides only for the servers it can deliver; Cline gets the
-- whole set of the agent in its own file. Servers of the environment are left out of
-- both: the set of the agent is exactly its mcp.json.
local clineFile = A.out .. "/cline-mcp.json"
A.write(clineFile, json.encode({ mcpServers = cline }))
print("Cline MCP settings: " .. clineFile .. " (" .. tostring(#servers) .. " servers)")
-- The MCP set of the agent is exactly its mcp.json: environment-level servers
-- are switched off for this project, so a dead one cannot fail the session open.
for name in pairs(environment) do
    if not saved[name] then
        saved[name] = { enabled = false }
        print("MCP server disabled for project " .. project .. ": " .. name)
    end
end
-- The agent works in the checkout of the job, never in a worktree of T3 Code.
T.override(project, saved, "local")
os.exit(0)
