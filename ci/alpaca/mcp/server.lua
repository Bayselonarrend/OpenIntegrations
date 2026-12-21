-- Stdio MCP for the Alpaca agents. One file in methods/ is one or more tools.
-- stdout is protocol only. Logs go to stderr.
-- A client may send one JSON object per line, or a Content-Length header.
-- The reply uses the same framing as the request that is being answered.

local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/../lib/alpaca.lua")
local json = A.json
local R = dofile(A.lib .. "/results.lua")(A)
local boundRun = arg[1]

-- T3 Code starts this server, so the job variables come from the session file.
A.load_session(A.out .. "/session.env")

local alpaca = A.norm(A.root)
local repo = A.norm(alpaca .. "/../..")
if repo == "" then repo = "." end
local ctx = {
    agent = A.session("ALPACA_AGENT"),
    notes = repo .. "/.agents/notes",
    agents = alpaca .. "/agents",
}

local function stderr(text)
    io.stderr:write(tostring(text) .. "\n")
end

local tools = {}
local by_name = {}

local paged = { compare_failures = true, gitlab_report = true, git_file = true, git_diff = true, notes_read = true, bsl_method = true,
    dictionary_lookup = true, task_context = true, changed_methods = true, read_range = true, find_text = true }

local function page_key(name)
    return name == "notes_read" and "part" or "page"
end

local function add_tool(tool)
    if type(tool) ~= "table" or type(tool.name) ~= "string" or type(tool.call) ~= "function" then
        error("bad tool in methods")
    end
    if by_name[tool.name] then error("duplicate tool " .. tool.name) end
    if paged[tool.name] then
        local key = page_key(tool.name)
        assert(not tool.inputSchema.properties[key], "Pagination conflict: " .. tool.name)
        tool.inputSchema.properties[key] = { type = "integer", minimum = 1 }
    end
    tools[#tools + 1] = tool
    by_name[tool.name] = tool
end

local methods_dir = dir .. "/methods"
for _, name in ipairs(A.listfiles(methods_dir)) do
    if name:match("%.lua$") then
        local loaded = assert(loadfile(name))()
        if type(loaded) ~= "table" then error("method file returned no tools: " .. name) end
        if type(loaded.name) == "string" then
            add_tool(loaded)
        else
            for i = 1, #loaded do add_tool(loaded[i]) end
        end
    end
end
stderr("alpaca mcp: " .. #tools .. " tools")

local framed = false

local function read_exact(n)
    local parts = {}
    local left = n
    while left > 0 do
        local part = io.stdin:read(left)
        if not part or part == "" then return nil end
        parts[#parts + 1] = part
        left = left - #part
    end
    return table.concat(parts)
end

local function next_message()
    local line = io.stdin:read("*l")
    if not line then return nil end
    if line:match("^%s*$") then return next_message() end
    local len = line:match("^[Cc]ontent%-[Ll]ength:%s*(%d+)%s*$")
    if len then
        framed = true
        while true do
            local header = io.stdin:read("*l")
            if not header or header == "" then break end
        end
        return read_exact(tonumber(len))
    end
    if line:sub(1, 1) == "{" then
        framed = false
        return line
    end
    stderr("alpaca mcp: ignored line")
    return next_message()
end

local function send(message)
    local text = json.encode(message)
    if framed then
        io.write("Content-Length: ", #text, "\r\n\r\n", text)
    else
        io.write(text, "\n")
    end
    io.flush()
end

local function reply(id, result)
    send({ jsonrpc = "2.0", id = id, result = result })
end

local function fail(id, code, message)
    send({ jsonrpc = "2.0", id = id, error = { code = code, message = message } })
end

local function tool_result(text, isError)
    return {
        content = json.array({ { type = "text", text = text } }),
        isError = isError and true or false,
    }
end

local function agent_allowed(tool)
    local id, run = A.session("ALPACA_AGENT"), A.session("ALPACA_RUN")
    if run == "" or not boundRun or boundRun ~= run then return false end
    if not R.permits(id, A.session("ALPACA_MODE"), tool.name) then return false end
    if type(tool.agents) ~= "table" then return true end
    for i = 1, #tool.agents do
        if tool.agents[i] == id then return true end
    end
    return false
end

local function listed_tools()
    local list = {}
    for _, tool in ipairs(tools) do
        if agent_allowed(tool) then
            list[#list + 1] = {
                name = tool.name,
                description = tool.description or "",
                inputSchema = tool.inputSchema or { type = "object", properties = {} },
            }
        end
    end
    return json.array(list)
end

-- A provider can start without discovering the project MCP. Both transports
-- dispatch through the same session check, role policy and result queue.
if arg[2]=="--list" then
    for _,tool in ipairs(listed_tools()) do print(tool.name) end
    return
end
local localCall = arg[2] == "--call"
local function count(tool, bytes, failed)
    local file = R.path(boundRun) .. "/mcp.json"
    local counters = json.decode(A.read(file) or '{"calls":0,"bytes":0,"fallback":0,"errors":0,"tools":{}}')
    counters.calls = counters.calls + 1
    counters.bytes = counters.bytes + bytes
    if localCall then counters.fallback = counters.fallback + 1 end
    if failed then counters.errors = counters.errors + 1 end
    counters.tools[tool] = (counters.tools[tool] or 0) + 1
    A.atomic(file, json.encode(counters))
end
local function handle(message)
    if type(message) ~= "table" then return end
    local id = message.id
    local method = message.method
    local params = type(message.params) == "table" and message.params or {}
    if id == nil then return end
    if method == "initialize" then
        reply(id, {
            protocolVersion = params.protocolVersion or "2024-11-05",
            capabilities = { tools = { listChanged = false } },
            serverInfo = { name = "alpaca", version = "0.1.0" },
        })
    elseif method == "ping" then
        reply(id, {})
    elseif method == "tools/list" then
        -- The server can start before the job writes session.env and can outlive
        -- that job: read the session again when answering.
        A.load_session(A.out .. "/session.env")
        ctx.agent = A.session("ALPACA_AGENT")
        local listed=listed_tools()
        if #listed>0 and boundRun then
            local marker=R.path(boundRun).."/native-list.txt"
            if not A.isfile(marker) then A.write(marker,tostring(#listed)) end
        end
        reply(id, { tools = listed })
    elseif method == "tools/call" then
        A.load_session(A.out .. "/session.env")
        ctx.agent = A.session("ALPACA_AGENT")
        local tool = by_name[tostring(params.name or "")]
        if not tool or not agent_allowed(tool) then
            reply(id, tool_result("unknown tool " .. tostring(params.name), true))
            return
        end
        local args = type(params.arguments) == "table" and params.arguments or {}
        local ok, text, err = pcall(tool.call, args, ctx)
        local failed = not ok or not text
        text = tostring(text or err or "error")
        local key = page_key(tool.name)
        local page = paged[tool.name] and math.max(1, math.floor(tonumber(args[key]) or 1)) or 1
        local offset = 1
        for i = 2, page do
            if offset > #text then break end
            offset = offset + #A.clip(text:sub(offset, offset + 11900), 11900)
        end
        text = text:sub(offset)
        if page>1 and text=="" then text="Нет следующей страницы" end
        if #text > 11900 then
            local tail = paged[tool.name] and (key .. "=" .. tostring(page + 1)) or "truncated"
            text = A.clip(text, 11900) .. "\n... (" .. tail .. ")"
        end
        count(tool.name, #text, failed)
        if localCall then
            io.write(text, "\n")
            if failed then os.exit(1) end
            return
        end
        reply(id, tool_result(text, failed))
    else
        fail(id, -32601, "Method not found")
    end
end

if localCall then
    local tool = by_name[arg[3]]
    assert(tool and agent_allowed(tool), "Unknown tool or inactive session")
    if arg[4] == "--schema" then
        print(json.encode(tool.inputSchema))
        return
    end
    local args = {}
    assert(not arg[5], "Pass one JSON object or use --stdin")
    if arg[4] then
        local raw = arg[4] == "--stdin" and io.read("*a") or arg[4]
        raw = raw:gsub("^\239\187\191", "")
        assert(raw:match("^%s*{"), "Expected a JSON object. Use --stdin for shell-sensitive arguments.")
        args = json.decode(raw)
    end
    assert(type(args) == "table" and args ~= json.null, "Expected JSON object")
    for _, key in ipairs(tool.inputSchema.required or {}) do
        assert(args[key] ~= nil and args[key] ~= json.null, "Missing " .. key .. ". Use --schema for parameters.")
    end
    for key in pairs(args) do
        assert(tool.inputSchema.properties[key], "Unknown parameter. Use --schema for parameters.")
    end
    handle({id = 1, method = "tools/call", params = {name = tool.name, arguments = args}})
    return
end

while true do
    local body = next_message()
    if not body then break end
    local ok, message = pcall(json.decode, body)
    if not ok then
        stderr("alpaca mcp: bad json")
        fail(nil, -32700, "Parse error")
    else
        local ran, err = pcall(handle, message)
        if not ran then
            stderr("alpaca mcp: " .. tostring(err))
            if type(message) == "table" and message.id ~= nil then
                fail(message.id, -32603, "Internal error")
            end
        end
    end
end
