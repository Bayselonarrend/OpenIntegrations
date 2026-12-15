-- One Alpaca session: a new T3 Code thread in the workspace of the job.
-- Usage: lua ci/alpaca/run-t3.lua ci/alpaca/out/task.md
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local T = dofile(dir .. "/lib/t3.lua")(A)

local taskFile = arg[1]
if not taskFile or not A.isfile(taskFile) then A.die("Task file not found: " .. tostring(taskFile)) end
if A.env("ALPACA_AGENT") == "" then A.die("ALPACA_AGENT is empty") end
if A.env("PATH") == "" then A.die("PATH is empty") end

local agent = A.agent(A.env("ALPACA_AGENT"))
local mode = A.trim(A.read(A.out .. "/mode.txt") or ""):lower()
-- Mechanical modes use the cheaper model set with low reasoning.
local easyModes = { ["translate-dict"] = true, ["pick-tests"] = true, ["explain-build"] = true }
local level = easyModes[mode] and "easy" or "hard"
local models = (agent.models or {})[level] or {}

-- Cline reads its MCP servers from its own file, never from the ACP session, so it
-- gets this file with exactly the servers of the agent (prepare-mcp.lua writes it).
local clineFile = A.abspath(A.out .. "/cline-mcp.json")
local function cline_provider(instance)
    return instance == "acpRegistry_cline" or instance:match("^acpRegistry_cline_") ~= nil
end

-- Cline reads MCP only from CLINE_MCP_SETTINGS_PATH in its own process env and
-- ignores the mcpServers of the ACP session. T3 Code reuses a live Cline process
-- (and its --cline-hub-daemon) across sessions (ProviderSessionManager.releaseIfStillIdle),
-- so a process started before this job wrote the variable keeps the old environment:
-- the alpaca MCP never starts and `say` is unavailable (AlpacaPipelines #119).
-- Kill the live Cline processes AFTER prepare_environment wrote the variable, so T3
-- Code respawns them with the environment that carries CLINE_MCP_SETTINGS_PATH.
local function cline_respawn(instance)
    if not cline_provider(instance) then return end
    if A.windows then
        A.exec("taskkill /F /IM cline.exe >nul 2>&1")
    else
        A.exec("pkill -f 'cline.*--acp' >/dev/null 2>&1; pkill -f 'cline-hub-daemon' >/dev/null 2>&1")
    end
    -- Give T3 Code a moment to notice the process died before the session starts.
    A.sleep(2)
end

-- Cline starts a session on its usage-billing provider; only the `cline-pass/...`
-- model slug moves it to the subscription, and the agent pays per token otherwise.
-- Pin the option the same way the model is pinned, so a session never bills.
local function billing_options(instance, model)
    local pinned = {}
    if not cline_provider(instance) then return pinned end
    local pass = tostring(model):match("^cline%-pass/") ~= nil
    pinned[#pinned + 1] = { id = "provider", value = pass and "cline-pass" or "cline" }
    return pinned
end

-- The MCP server is started by T3 Code, not by Jenkins, so the session context travels in a file.
local context = {}
for _, name in ipairs({
    "ALPACA_AGENT", "ALPACA_ISSUE", "ALPACA_BRANCH", "ALPACA_REASON", "ALPACA_CYCLE", "ALPACA_MAX", "PATH",
}) do
    local value = A.env(name)
    if value ~= "" then context[#context + 1] = name .. "=" .. value end
end
A.write(A.out .. "/session.env", table.concat(context, "\n") .. "\n")

-- What the session leaves behind: the tree and the files the agent writes its decisions to.
-- The run itself writes t3-thread.* and the spawn scripts of T.run; they are not counted.
local function trace()
    local state = A.capture({ "git", "status", "--porcelain" })
    local names = {}
    for _, file in ipairs(A.listfiles(A.out)) do
        local name = file:gsub("\\", "/"):match("[^/]+$")
        if not name:match("^t3%-") and not name:match("%-t3%.") and name ~= "session.env"
            and name ~= "mode.txt" and name ~= "task.md" then
            names[#names + 1] = name .. ":" .. tostring(A.filesize(file))
        end
    end
    table.sort(names)
    return state .. table.concat(names, "\n")
end

local workspace = A.cwd()
local fullTask = A.abspath(taskFile)
local prompt = "Read and follow " .. fullTask
    .. ". git, gh and publish-addins are forbidden, including by full path. Jenkins runs them."
if agent.readThreads then
    -- Nikita reads the sessions of the other agents to analyze failures; read-only.
    prompt = prompt .. " Reading other T3 Code threads is allowed for analysis: thread list and thread read only."
        .. " Sending to, launching or cancelling other threads is forbidden."
        .. " The T3 Code tools for pull requests, branches, issues, comments and schedules are forbidden too."
else
    prompt = prompt .. " The T3 Code tools for pull requests, branches, issues, comments, schedules and other threads are forbidden too."
end
local title = "Alpaca " .. agent.id .. " " .. (mode ~= "" and mode or "session")
    .. " #" .. A.env("ALPACA_ISSUE") .. " cycle " .. A.env("ALPACA_CYCLE")

-- The models go in the order of agent.json. A provider that is switched off or cannot
-- start is skipped. A session that failed after doing work also falls through after
-- its cancellation retries, but its files and session decisions are left intact.
-- A `cancelled` run gets up to two more turns on the same thread: the provider stream
-- sometimes drops mid-turn, and the next turn continues from what is already done.
-- Cline can also return stopReason=cancelled after MCP calls or file changes, so an
-- unchanged tree is not a reason to abandon the session's context.
-- A provider also stops a turn at its request limit and keeps the thread with its
-- tool results ("send a message to continue"): the same two turns finish the task
-- or at least the decision the agent had already taken (AlpacaWork #129).
local before = trace()
local code = 1
local used = nil
local function turn_limit(result)
    local err = tostring(result and result.error or "")
    return err:find("request limit", 1, true) ~= nil
        or err:find("turn limit", 1, true) ~= nil
        or err:find("send a message to continue", 1, true) ~= nil
end
-- A session that dies before the first print leaves the job a bare exit code.
-- Name the agent, mode and model count up front so a silent stop is debuggable.
print("run-t3: agent " .. agent.id .. ", mode " .. (mode ~= "" and mode or "session")
    .. ", level " .. level .. ", models " .. tostring(#models))
local project = A.trim(A.read(A.out .. "/t3-project.txt") or "")
if project ~= "" then
    local servers = table.concat(T.project_servers(project), ", ")
    print("run-t3: project MCP servers: " .. (servers ~= "" and servers or "(none)"))
end
io.stdout:flush()

local function try_models()
    for _, want in ipairs(models) do
        local instance = T.instance(want.provider)
        if instance and cline_provider(instance) and not A.isfile(clineFile) then
            print("Model skipped: missing Cline MCP settings for " .. want.model)
        elseif not instance then
            print("Model skipped: " .. want.model .. " has no enabled provider in T3 Code")
        else
            local path = A.abspath(dir .. "/deny") .. (A.windows and ";" or ":") .. A.env("PATH")
            T.prepare_environment(instance, path, cline_provider(instance) and clineFile or nil)
            if cline_provider(instance) then
                -- Confirm the variable actually reached settings.json before relying on it.
                local seen = T.provider_env(instance, "CLINE_MCP_SETTINGS_PATH")
                print("Cline MCP settings path in provider env: " .. (seen ~= "" and seen or "(MISSING)"))
                -- Respawn the live Cline process so it picks up that environment.
                cline_respawn(instance)
            end
            local options = billing_options(instance, want.model)
            if want.thinking and want.thinking ~= "" and agent.thinking and agent.thinking ~= "" then
                local effort = easyModes[mode] and "low" or agent.thinking
                if effort == "medium" and tostring(want.model):match("^kimi%-code/") then effort = "high" end
                options[#options + 1] = { id = want.thinking, value = effort }
            end
            local result
            code, result = T.run({
                workspace = workspace,
                title = title,
                prompt = prompt,
                provider = instance,
                model = want.model,
                options = options,
            })
            used = instance .. "/" .. want.model
            if cline_provider(instance) then
                local pass = tostring(want.model):match("^cline%-pass/") ~= nil
                print("Cline billing pinned: provider=" .. (pass and "cline-pass" or "cline") .. " for " .. want.model)
            end
            local tries = 0
            while code == 1 and result and tries < 2
                and (result.status == "cancelled" or turn_limit(result)) do
                tries = tries + 1
                if result.status == "cancelled" then
                    print("The session was cancelled, continuing the same thread (" .. tries .. ")")
                    code, result = T.resume(result.threadId, "The run was interrupted. Continue the task from where it stopped.")
                else
                    print("The session hit the provider's request limit, continuing the same thread (" .. tries .. ")")
                    code, result = T.resume(result.threadId, "The turn stopped at the provider's request limit. Continue from where it stopped. If the task is already done, answer briefly and finish.")
                end
            end
            io.stdout:flush()
            if code ~= 1 then return end
            if result and result.threadId then
                print(T.show(result.threadId, 4))
            end
            if trace() ~= before then
                print("Model stopped after doing work: " .. want.model)
            else
                print("Model skipped: " .. want.model .. " failed before it did anything")
            end
        end
        io.stdout:flush()
    end
end

try_models()
-- No model even started: the provider list or the settings can be momentarily
-- unreadable while T3 Code reloads them. One short pause and a second pass cost
-- nothing, because nothing ran yet.
if code == 1 and not used then
    print("run-t3: no model started, retrying once")
    io.stdout:flush()
    A.sleep(3)
    try_models()
end
if code == 1 and not used then
    print("run-t3: no model could start; check providerInstances in T3 Code settings and the agent models list")
    io.stdout:flush()
end
-- The hidden comment marker carries the model of this build; stamp_job trusts
-- the file only while its BUILD_NUMBER matches, so a stale one is ignored.
if used then
    A.write(A.out .. "/t3-model.txt", A.env("BUILD_NUMBER") .. " " .. used .. "\n")
end
io.stdout:flush()
os.exit(code)
