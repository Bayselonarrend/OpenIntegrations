local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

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

local function plain_replace(text, key, replacement)
    local out, i = {}, 1
    while true do
        local j = text:find(key, i, true)
        if not j then
            out[#out + 1] = text:sub(i)
            break
        end
        out[#out + 1] = text:sub(i, j - 1)
        out[#out + 1] = replacement
        i = j + #key
    end
    return table.concat(out)
end

local function resolve(path, root)
    local expanded = plain_replace(path, "${workspaceFolder}", root:gsub("\\", "/")):gsub("\\", "/")
    if not expanded:match("^%a:") and not expanded:match("^/") then
        expanded = root:gsub("\\", "/") .. "/" .. expanded:gsub("^%./", "")
    end
    return A.norm(expanded)
end

local function url_name(url)
    return url:gsub("%?.*$", ""):gsub("#.*$", ""):match("([^/]+)$")
end

local root = A.cwd()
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
local connected = A.read(agentMcp)
local marker = "${JENKINS_MCP_BASIC}"
if connected:find(marker, 1, true) then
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
    connected = plain_replace(connected, marker, basic)
end
local function with_agent(text, agentId)
    local data = A.decode(text, "mcp.json")
    local servers = type(data) == "table" and data.mcpServers or nil
    local alpaca = type(servers) == "table" and servers.alpaca or nil
    if type(alpaca) ~= "table" then return text end
    local env = alpaca.env
    if type(env) ~= "table" or env == A.json.null then env = {} end
    env.ALPACA_AGENT = agentId
    alpaca.env = env
    return A.json.encode(data)
end

local function platform_dir(cfg)
    local localCfg = node(cfg, "local")
    local exe = node(node(localCfg, "onecConfig"), "value")
    if type(exe) ~= "string" or exe == "" then return nil end
    exe = exe:gsub("\\", "/")
    return exe:match("^(.*)/bin/[^/]+$")
end

local platformConfig = config
local mainPlatform = git_show("origin/main:ci/config_global.json")
if mainPlatform then
    platformConfig = A.decode(mainPlatform, "origin/main:ci/config_global.json")
end
local platformPath = platform_dir(platformConfig)
if platformPath then
    connected = connected:gsub('("%-%-platform%-path"%s*,%s*")[^"]+(")', "%1" .. platformPath .. "%2")
end

print("MCP config: " .. agent.id)
connected = with_agent(connected, agent.id)

A.mkdirs(".cursor")
A.write(".cursor/mcp.json", connected)
A.mkdirs(A.out .. "/cursor-config")
local rootUrl = root:gsub("\\", "/")
A.write(A.out .. "/cursor-config/mcp.json", plain_replace(connected, "${workspaceFolder}", rootUrl))

local cacheRel = tostring(node(node(mcp, "cachePath"), "value") or "")
if cacheRel == "" then cacheRel = "./.agents/mcp/cache" end
local cacheDir = resolve(cacheRel, root):gsub("/+$", "")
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
os.exit(0)
