-- One Alpaca session: a new T3 Code thread in the workspace of the job.
-- Usage: lua ci/alpaca/run-t3.lua ci/alpaca/out/task.md
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local T = dofile(dir .. "/lib/t3.lua")(A)

local R = dofile(A.lib .. "/results.lua")(A)
local usage = dofile(A.lib .. "/usage.lua")(A, T.home())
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

-- The MCP server is started by T3 Code, not by GitLab CI, so the session context travels in a file.
local context = {}
for _, name in ipairs({
    "ALPACA_AGENT", "ALPACA_ISSUE", "ALPACA_BRANCH", "ALPACA_REASON", "ALPACA_CYCLE", "ALPACA_MAX", "PATH",
}) do
    local value = A.env(name)
    if value ~= "" then context[#context + 1] = name .. "=" .. value end
end
local head = A.trim((A.capture({ "git", "rev-parse", "HEAD" })))
assert(#head == 40, "Missing session revision")
local attempt = 0
local function begin_attempt(project)
    attempt = attempt + 1
    local id = table.concat({ agent.id, A.env("BUILD_NUMBER"), mode, os.time(), attempt }, "-")
    local file = A.out .. "/session.env"
    local extra = { "ALPACA_RUN=" .. id, "ALPACA_MODE=" .. mode, "ALPACA_HEAD=" .. head }
    A.atomic(file, table.concat(context, "\n") .. "\n" .. table.concat(extra, "\n") .. "\n")
    A.atomic(R.path(id) .. "/request.json", A.json.encode({id=id, mode=mode, agent=agent.id,
        head=head, issue=A.env("ALPACA_ISSUE"), build=A.env("BUILD_NUMBER")}))
    T.bind(project, id)
    return id
end

local workspace = A.cwd()
local fullTask = A.abspath(taskFile)
local prompt = "Read and follow " .. fullTask
    .. ". git, gh and publish-addins are forbidden, including by full path. The CI job runs them."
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

-- Retry interruptions on the same thread. Change models only while the
-- working tree and decisions are untouched.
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

local quotaSkipped = false
local function try_models()
    for _, want in ipairs(models) do
        local instance = T.instance(want.provider, usage.blocked)
        if instance and usage.blocked(instance) then
            quotaSkipped = true
            print("Model skipped: provider quota cooldown " .. instance)
        elseif not instance then
            print("Model skipped: " .. want.model .. " has no enabled provider in T3 Code")
        else
            local before = A.capture({ "git", "status", "--porcelain", "-uall" })
            local patch = A.capture({ "git", "diff", "--no-ext-diff", "HEAD", "--" })
            local id, started = begin_attempt(project), os.time()
            local path = A.abspath(dir .. "/deny") .. (A.windows and ";" or ":") .. A.env("PATH")
            T.prepare_environment(instance, path)
            local options = {}
            if want.thinking and want.thinking ~= "" and agent.thinking and agent.thinking ~= "" then
                local effort = easyModes[mode] and "low" or agent.thinking
                if effort == "medium" and tostring(want.model):match("^kimi%-code/") then effort = "high" end
                options[#options + 1] = { id = want.thinking, value = effort }
            end
            local result
            code, result = T.run({
                workspace = workspace,
                title = title,
                prompt = T.agent_prompt(prompt, id),
                provider = instance,
                model = want.model,
                options = options,
            })
            used = instance .. "/" .. want.model
            local tries = 0
            while mode ~= "maintenance" and code == 1 and result and tries < 2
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
            os.remove(A.out .. "/session.env")
            T.restore_environment()
            local counters = A.json.decode(A.read(R.path(id) .. "/mcp.json") or "{}")
            print("Alpaca MCP discovery="..(A.read(R.path(id).."/native-list.txt") or "unobserved")
                .." native calls="..((counters.calls or 0)-(counters.fallback or 0)).." CLI calls="..(counters.fallback or 0))
            usage.log(instance, result, { id = id, agent = agent.id, mode = mode, model = want.model,
                seconds = os.time() - started, resumes = tries, taskBytes = A.filesize(taskFile),
                calls = counters.calls or 0, toolBytes = counters.bytes or 0,
                fallback = counters.fallback or 0, toolErrors = counters.errors or 0, tools = counters.tools })
            assert(head == A.trim((A.capture({ "git", "rev-parse", "HEAD" }))), "HEAD changed during session")
            R.clear(mode)
            if code == 0 and not R.complete(mode, R.read(id)) then
                print("Missing required MCP decision: " .. mode)
                code = 1
            end
            local recorded = R.export(id, agent.id, mode, head, code == 0)
            if mode == "maintenance" or code ~= 1 or recorded then return end
            if before ~= A.capture({ "git", "status", "--porcelain", "-uall" })
                or patch ~= A.capture({ "git", "diff", "--no-ext-diff", "HEAD", "--" }) then
                print("Stopped after partial edits, no automatic model switch")
                return
            end
        end
        io.stdout:flush()
    end
end

try_models()
-- No model even started: the provider list or the settings can be momentarily
-- unreadable while T3 Code reloads them. One short pause and a second pass cost
-- nothing, because nothing ran yet.
if code == 1 and not used and not quotaSkipped then
    print("run-t3: no model started, retrying once")
    io.stdout:flush()
    A.sleep(3)
    try_models()
end
if code == 1 and not used then
    print(quotaSkipped and "run-t3: no model available during quota cooldown" or "run-t3: no enabled provider")
    io.stdout:flush()
end
-- The hidden comment marker carries the model of this build; stamp_job trusts
-- the file only while its BUILD_NUMBER matches, so a stale one is ignored.
if used then
    A.write(A.out .. "/t3-model.txt", A.env("BUILD_NUMBER") .. " " .. used .. "\n")
end
io.stdout:flush()
os.exit(code)
