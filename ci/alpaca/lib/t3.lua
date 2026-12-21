-- T3 Code for the Alpaca jobs: the t3 command, its settings file and one agent thread.
local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then src = src:sub(2) end
src = src:gsub("\\", "/")

return function(A)
    local json = A.json
    local T = {}

    function T.home()
        local home = A.env("T3CODE_HOME")
        if home == "" then
            home = (A.windows and A.env("USERPROFILE") or A.env("HOME")) .. "/.t3"
        end
        return (home:gsub("\\", "/"):gsub("/+$", ""))
    end

    local function version_key(name)
        local a, b, c = name:match("^(%d+)%.(%d+)%.(%d+)")
        if not a then return nil end
        return tonumber(a) * 1000000 + tonumber(b) * 1000 + tonumber(c)
    end

    local cached = nil

    function T.exe()
        if cached then return cached end
        local home = T.home()
        local user = A.windows and A.env("USERPROFILE") or A.env("HOME")
        local bin = A.windows and "t3.exe" or "t3"
        local best, bestKey = nil, nil
        for _, name in ipairs(A.listdirs(home .. "/runtime/versions")) do
            local key = version_key(name)
            local cand = home .. "/runtime/versions/" .. name .. "/" .. bin
            if key and A.isfile(cand) and (not bestKey or key > bestKey) then
                best, bestKey = cand, key
            end
        end
        if not best then best = A.which("t3") end
        if not best and A.isfile(home .. "/bin/" .. bin) then best = home .. "/bin/" .. bin end
        if not best then
            local shim = user .. "/.local/bin/" .. (A.windows and "t3.cmd" or "t3")
            if A.isfile(shim) then best = shim end
        end
        cached = best
        return best
    end

    local function command()
        local exe = T.exe()
        if not exe then A.die("t3 command not found. Install T3 Code on this agent.") end
        return exe
    end

    function T.settings_file()
        return T.home() .. "/userdata/settings.json"
    end

    local function read_settings()
        local file = T.settings_file()
        local text = A.read(file)
        if not text then A.die("T3 Code settings not found: " .. file) end
        return file, A.decode(text, file), text
    end

    -- T3 Code reads the file as soon as it is saved. Write the new copy beside it
    -- and replace the target in one rename: a partial write never reaches the
    -- server, and the file never disappears. Deleting it first dropped the
    -- settings watch, so a saved override could stay unseen until a restart.
    local function save_settings(file, settings)
        local part = file .. ".alpaca"
        A.write(part, json.encode(settings))
        local ok
        if A.windows then
            local from = part:gsub("/", "\\")
            local to = file:gsub("/", "\\")
            ok = A.exec("move /y " .. A.quote(from) .. " " .. A.quote(to) .. " >nul") == 0
        else
            ok = os.rename(part, file)
        end
        if not ok then
            os.remove(part)
            A.die("Could not save " .. file)
        end
    end

    -- The provider instance is where T3 Code takes the environment of everything the
    -- agent runs, and its PATH replaces the inherited one.
    function T.instance(candidates, blocked)
        local fallback
        local _, settings = read_settings()
        local instances = settings.providerInstances
        if type(instances) ~= "table" or instances == json.null then return nil end
        for _, id in ipairs(candidates or {}) do
            local provider = instances[id]
            if type(provider) == "table" and provider ~= json.null and provider.enabled ~= false then
                if not blocked or not blocked(id) then return id end
                fallback = fallback or id
            end
        end
        return fallback
    end

    function T.environment_servers()
        local _, settings = read_settings()
        local servers = settings.mcpServers
        if type(servers) ~= "table" or servers == json.null then return {} end
        return servers
    end

    function T.bind(project, run)
        local _, settings = read_settings()
        local server = assert(settings.projectSettingsOverrides[project].mcpServers.alpaca, "Missing alpaca MCP")
        server.transport.args[2] = run
        T.override(project, { alpaca = server })
    end

    local function set_env(provider, name, value)
        local env = provider.environment
        if not env or env == json.null then
            env = json.array({})
            provider.environment = env
        end
        for _, variable in ipairs(env) do
            if tostring(variable.name):upper() == name then
                if variable.value == value then return false end
                variable.value = value
                return true
            end
        end
        env[#env + 1] = { name = name, value = value, sensitive = false }
        return true
    end

    -- Restore the original provider PATH even after an interrupted run.
    function T.prepare_environment(instance, path)
        local file, settings = read_settings()
        local provider = settings.providerInstances and settings.providerInstances[instance]
        if not provider or provider == json.null then
            A.die("Provider instance " .. instance .. " is not in " .. file)
        end
        local previous = {}
        for _, variable in ipairs(provider.environment or {}) do
            local key = tostring(variable.name):upper()
            if key == "PATH" then previous[key] = variable end
        end
        A.atomic(A.out .. "/provider.json", json.encode({ instance = instance, previous = previous }))
        local changed = set_env(provider, "PATH", path)
        if changed then save_settings(file, settings) end
    end

    function T.restore_environment()
        local path = A.out .. "/provider.json"
        local data = A.read(path)
        if not data then return end
        local snapshot = json.decode(data)
        local file, settings = read_settings()
        local provider = settings.providerInstances[snapshot.instance]
        if not provider then A.die("Missing provider " .. snapshot.instance) end
        local env = provider.environment or json.array({})
        for i = #env, 1, -1 do
            local key = tostring(env[i].name):upper()
            if key == "PATH" then table.remove(env, i) end
        end
        for _, variable in pairs(snapshot.previous) do env[#env + 1] = variable end
        provider.environment = env
        save_settings(file, settings)
        assert(os.remove(path))
    end

    -- The project of a checkout. Each GitLab CI workspace is its own project.
    -- The id is resolved through T3 Code every time, not taken from the remembered
    -- file alone: the record of an id T3 no longer knows is dropped from the settings
    -- on the next start, and an override written for it never reaches the session.
    function T.project(root, title)
        local remembered = A.trim(A.read(A.out .. "/t3-project.txt") or "")
        -- Rename resolves the checkout by path and prints the current id, so it never
        -- answers with a stale one and creates nothing.
        local text = A.capture({ command(), "project", "rename", root, title })
        local id = text:match("[Pp]roject (%x+%-%x+%-%x+%-%x+%-%x+)")
        if not id then
            text = A.capture({ command(), "project", "add", root, "--title", title })
            id = text:match("Added project (%x+%-%x+%-%x+%-%x+%-%x+)")
        end
        if not id then
            text = A.capture({ command(), "thread", "list", "--project", root, "--json" })
            id = text:match('"projectId"%s*:%s*"([^"]+)"')
        end
        if not id then A.die("Could not find the T3 Code project of " .. root) end
        if remembered ~= "" and remembered ~= id then
            print("The T3 Code project of this workspace changed: " .. remembered .. " -> " .. id)
        end
        A.mkdirs(A.out)
        A.write(A.out .. "/t3-project.txt", id .. "\n")
        return id
    end

    -- Names of the servers the settings file holds for the project right now.
    -- prepare-mcp.lua writes them before the session; what is left by the time
    -- the thread starts says whether T3 Code kept the override.
    function T.project_servers(projectId)
        local _, settings = read_settings()
        local overrides = settings.projectSettingsOverrides
        local project = type(overrides) == "table" and overrides[projectId] or nil
        local mcp = type(project) == "table" and project.mcpServers or nil
        local names = {}
        for name, server in pairs(type(mcp) == "table" and mcp or {}) do
            if server.enabled ~= false then names[#names + 1] = tostring(name) end
        end
        table.sort(names)
        return names
    end

    -- Settings of one project: its MCP servers and, with `mode`, where its threads work.
    -- A server set to false is removed from the project.
    local function same(a, b)
        if a == b then return true end
        if type(a) ~= "table" or type(b) ~= "table" then return false end
        if a == json.null or b == json.null then return false end
        for k, v in pairs(a) do
            if not same(v, b[k]) then return false end
        end
        for k in pairs(b) do
            if a[k] == nil then return false end
        end
        return true
    end

    function T.override(projectId, servers, mode)
        local file, settings = read_settings()
        local overrides = settings.projectSettingsOverrides
        if type(overrides) ~= "table" or overrides == json.null then
            overrides = {}
            settings.projectSettingsOverrides = overrides
        end
        local project = overrides[projectId]
        if type(project) ~= "table" or project == json.null then
            project = {}
            overrides[projectId] = project
        end
        local mcp = project.mcpServers
        if type(mcp) ~= "table" or mcp == json.null then
            mcp = {}
            project.mcpServers = mcp
        end
        local changed = false
        for name, server in pairs(servers) do
            local want = (server ~= false) and server or nil
            if not same(mcp[name], want) then
                mcp[name] = want
                changed = true
            end
        end
        if mode and project.defaultThreadEnvMode ~= mode then
            project.defaultThreadEnvMode = mode
            changed = true
        end
        -- An unchanged override must not rewrite settings: every rewrite makes
        -- T3 Code reload and reconnect the MCP servers of the running threads.
        if changed then
            save_settings(file, settings)
            -- T3 Code drops the record of a project it does not know, quietly and on
            -- its next start, so a written override is verified instead of assumed:
            -- the session starts without its MCP tools and fails on the missing
            -- comment otherwise, far from the cause.
            local _, reread = read_settings()
            local written = type(reread.projectSettingsOverrides) == "table"
                and reread.projectSettingsOverrides[projectId] or nil
            if type(written) ~= "table" or written == json.null then
                A.die("T3 Code lost the MCP override of project " .. projectId
                    .. "; the project id is not the one of this workspace")
            end
        end
    end

    -- One agent turn: a new thread of the checkout, or a new turn of an interrupted one.
    -- Exit code: 0 completed, 2 waiting for a person, 1 anything else.
    function T.wait_client(argv, logName)
        local log = A.out .. "/" .. logName
        local exitfile = A.out .. "/t3-thread.exit"
        local proc = A.spawn({ argv = argv, log = log, exitfile = exitfile, cwd = A.cwd(), tag = "t3" })
        if not proc then A.die("t3 thread did not start") end
        local beat = os.time()
        while A.alive(proc) do
            A.sleep(10)
            if os.time() - beat >= 300 then
                print("T3 Code thread is still running")
                io.stdout:flush()
                beat = os.time()
            end
        end
        A.sleep(1)
        local code = A.finish(proc) or 1
        local lines = A.lines(A.read(log) or "")
        local result = nil
        for index = #lines, 1, -1 do
            if lines[index]:sub(1, 1) == "{" then
                local ok, value = pcall(json.decode, A.trim(lines[index]))
                if ok and type(value) == "table" and value.threadId then result = value end
                break
            end
        end
        if not result then
            print("No structured response from T3 Code, exit " .. tostring(code))
            return (code == 0) and 1 or code, nil
        end
        A.write(A.out .. "/t3-thread.txt", tostring(result.threadId) .. "\n")
        print("T3 Code thread " .. tostring(result.threadId) .. ": " .. tostring(result.status))
        if type(result.error) == "string" and result.error ~= "" then
            print("T3 Code error: " .. A.clip((A.redact(A.limit(result.error, 5))), 1200))
        end
        if result.status == "completed" then return 0, result end
        if result.status == "waiting" then return 2, result end
        return 1, result
    end

    function T.agent_prompt(prompt, id)
        -- Git Bash on the Windows worker resolves lua.exe even when lua is missing.
        local lua = A.windows and "lua.exe" or "lua"
        return prompt .. " Use native Alpaca MCP first. Check the session tool catalog for server alpaca (e.g. mcp__alpaca__task_context when permitted)."
            .. " If tools are deferred, use tool_search for alpaca and tool_call for the returned name."
            .. " Use only tools listed for this session. Never retry a denied operation through another transport."
            .. " Only if native Alpaca MCP is unavailable after discovery, use " .. lua .. " ci/alpaca/mcp/server.lua "
            .. id .. " --call NAME. Append --schema for help or --stdin for UTF-8 JSON from stdin. Omit --stdin for empty arguments. Use --list instead of --call NAME to list available tools."
    end

    function T.run(opts)
        assert(not opts.prompt:find("[\r\n]"), "T3 launcher prompt must fit one line")
        local argv = { command(), "thread", "start", opts.workspace, opts.prompt, "--title", opts.title, "--json" }
        if opts.provider then
            argv[#argv + 1] = "--provider"
            argv[#argv + 1] = opts.provider
            argv[#argv + 1] = "--model"
            argv[#argv + 1] = opts.model
            for _, option in ipairs(opts.options or {}) do
                argv[#argv + 1] = "--option"
                argv[#argv + 1] = option.id .. "=" .. option.value
            end
        end
        argv[#argv + 1] = "--wait"
        print("T3 Code thread: " .. tostring(opts.provider) .. "/" .. tostring(opts.model))
        io.stdout:flush()
        return T.wait_client(argv, "t3-thread.log")
    end

    -- A run can end in `cancelled` when the provider stream drops mid-turn. The same
    -- thread takes a new turn and continues from what it has already done.
    function T.resume(threadId, message)
        local argv = { command(), "thread", "send", threadId, message, "--wait", "--json" }
        return T.wait_client(argv, "t3-resume.log")
    end

    return T
end
