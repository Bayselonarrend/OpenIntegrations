-- Release checklist driver. Commands: check, open <version>, next, done, block.
-- State lives in the main PR body between release-state markers.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local BEGIN = "<!-- release-state"
local END = "-->"
local OWNER = "bayselonarrend"

local function now()
    return os.date("!%Y-%m-%dT%H:%M:%SZ")
end

local function checklist()
    local path = "service/release-checklist.json"
    local value = A.decode(A.read(path), path)
    local steps = value.steps
    if type(steps) ~= "table" or #steps == 0 then A.die("release checklist is empty") end
    return steps
end

local function version_ok(value)
    return tostring(value or ""):match("^%d+%.%d+%.%d+$") ~= nil
end

local function branch_of(version)
    return "release/" .. version
end

local function addins_of(version)
    return "addins-release-" .. version
end

local function write_action(lines)
    A.mkdirs(A.out)
    A.write(A.out .. "/release-next.txt", table.concat(lines, "\n") .. "\n")
end

local function git_ok(args)
    local code = A.run(args)
    if code ~= 0 then A.die(table.concat(args, " ") .. " failed with " .. tostring(code)) end
end

local function has_branch(name)
    local text, code = A.capture({ "git", "ls-remote", "--heads", "origin", "refs/heads/" .. name })
    if code ~= 0 then A.die("git ls-remote failed") end
    return A.trim(text) ~= ""
end

local function list_prs()
    return A.json_out({
        "gh", "pr", "list", "--repo", A.repo, "--state", "open", "--limit", "40",
        "--json", "number,headRefName,baseRefName,body,title",
    }, "gh pr list") or {}
end

local function find_main(version)
    local head = branch_of(version)
    for _, pr in ipairs(list_prs()) do
        if type(pr) == "table" and pr.headRefName == head and pr.baseRefName == "main" then
            return pr
        end
    end
    return nil
end

local function find_any()
    local found = nil
    for _, pr in ipairs(list_prs()) do
        if type(pr) == "table" and tostring(pr.headRefName or ""):match("^release/%d+%.%d+%.%d+$")
            and pr.baseRefName == "main" then
            if not found or tostring(pr.number) > tostring(found.number) then found = pr end
        end
    end
    return found
end

local function parse_state(body)
    body = tostring(body or "")
    local at = body:find(BEGIN, 1, true)
    if not at then return nil end
    local finish = body:find(END, at + #BEGIN, true)
    if not finish then return nil end
    local blob = A.trim(body:sub(at + #BEGIN, finish - 1))
    if blob == "" then return nil end
    return A.decode(blob, "release-state")
end

local function render_body(previous, state)
    local blob = BEGIN .. "\n" .. A.json.encode(state) .. "\n" .. END
    local body = tostring(previous or "")
    local at = body:find(BEGIN, 1, true)
    if not at then
        if A.trim(body) ~= "" then body = A.trim(body) .. "\n\n" end
        return body .. blob .. "\n"
    end
    local finish = body:find(END, at + #BEGIN, true)
    if not finish then return body .. "\n" .. blob .. "\n" end
    return body:sub(1, at - 1) .. blob .. body:sub(finish + #END)
end

local function pr_view(number)
    return A.json_out({
        "gh", "pr", "view", tostring(number), "--repo", A.repo,
        "--json", "number,body,comments,headRefName",
    }, "gh pr view")
end

local function write_local(state)
    A.mkdirs(A.out)
    A.write(A.out .. "/pr.txt", tostring(state.mainPr))
    A.write(A.out .. "/release-state.json", A.json.encode(state) .. "\n")
    A.write(A.out .. "/release-branch.txt", tostring(state.branch) .. "\n" .. tostring(state.addinsBranch) .. "\n")
    A.write(A.out .. "/release-prs.txt", tostring(state.mainPr) .. "\n" .. tostring(state.addinsPr) .. "\n")
end

local function save_state(state)
    local view = pr_view(state.mainPr)
    local file = A.out .. "/release-body.md"
    write_local(state)
    A.write(file, render_body(view.body, state))
    git_ok({ "gh", "pr", "edit", tostring(state.mainPr), "--repo", A.repo, "--body-file", file })
end

local function load_state(pr)
    local state = parse_state(pr.body)
    if not state then A.die("PR " .. tostring(pr.number) .. " has no release state") end
    state.mainPr = tonumber(pr.number)
    return state
end

local function empty_commit(message)
    local agent = A.agent("ksenia")
    local file = A.out .. "/release-empty.txt"
    A.mkdirs(A.out)
    A.write(file, message .. "\n")
    local code = A.with_identity(agent, function()
        return A.run({ "git", "commit", "--allow-empty", "-F", file })
    end)
    if code ~= 0 then A.die("empty commit failed") end
end

local function ensure_branch(name, from, message)
    git_ok({ "git", "fetch", "origin", from })
    if has_branch(name) then
        git_ok({ "git", "checkout", "-B", name, "origin/" .. name })
        return
    end
    git_ok({ "git", "checkout", "-B", name, "origin/" .. from })
    empty_commit(message)
    git_ok({ "git", "push", "-u", "origin", "HEAD:" .. name })
end

local function create_pr(head, base, title, body)
    local existing = nil
    for _, pr in ipairs(list_prs()) do
        if type(pr) == "table" and pr.headRefName == head and pr.baseRefName == base then
            existing = tostring(pr.number)
        end
    end
    if existing then return existing end
    local payload = A.out .. "/release-pr.json"
    A.write(payload, A.json.encode({
        title = title,
        head = head,
        base = base,
        body = body,
        draft = true,
    }))
    local text, code = A.capture({
        "gh", "api", "--method", "POST", "repos/" .. A.repo .. "/pulls", "--input", payload,
    })
    if code ~= 0 then A.die("gh pr create failed with " .. tostring(code)) end
    local created = A.decode(text, "gh pr create")
    if not created or not created.number then A.die("pull request for " .. head .. " was not created") end
    return tostring(created.number)
end

local function job_lines(step)
    local lines = {}
    local function add(name)
        name = tostring(name or "")
        if name == "" then return end
        local flags = {}
        if type(step.flags) == "table" then
            for _, flag in ipairs(step.flags) do
                if tostring(flag) ~= "" then flags[#flags + 1] = tostring(flag) end
            end
        end
        if #flags > 0 then
            lines[#lines + 1] = name .. "|" .. table.concat(flags, ",")
        else
            lines[#lines + 1] = name
        end
    end
    if type(step.jobs) == "table" then
        for _, name in ipairs(step.jobs) do add(name) end
    else
        add(step.job)
    end
    if #lines == 0 then A.die("step " .. tostring(step.id) .. " has no job") end
    return lines
end

local function step_at(state)
    local steps = checklist()
    local index = tonumber(state.step) or 1
    return steps, index, steps[index]
end

local function comment_queue(text)
    A.mkdirs(A.out)
    if not text:find("<!-- alpaca -->", 1, true) then
        text = "<!-- alpaca -->\n\n" .. text
    end
    if text:sub(-1) ~= "\n" then text = text .. "\n" end
    A.write(A.out .. "/comment.md", text)
end

local function mentions(body, login)
    return tostring(body or ""):lower():find("@" .. login:lower(), 1, true) ~= nil
end

local function is_stop(body)
    local text = tostring(body or ""):lower()
    return text:find("стоп", 1, true) or text:find("нельзя", 1, true) or text:find("останови", 1, true)
end

local function reply_ready(state)
    local view = pr_view(state.mainPr)
    local comments = type(view.comments) == "table" and view.comments or {}
    local login = tostring(state.waitFor or "")
    local asked = tostring(state.askedAt or "")
    local latest = nil
    for _, item in ipairs(comments) do
        if type(item) == "table" then
            local who = ""
            if type(item.author) == "table" and item.author.login then who = item.author.login end
            local at = tostring(item.createdAt or "")
            local body = tostring(item.body or "")
            if who == login and at > asked and mentions(body, "KseniaTheAlpaca") then
                if not latest or at > latest.at then
                    latest = { at = at, body = body }
                end
            end
        end
    end
    if not latest then return false end
    if is_stop(latest.body) then return false end
    if login ~= OWNER and mentions(latest.body, OWNER) then return false end
    return true
end

local function emit(state)
    local _, _, step = step_at(state)
    A.mkdirs(A.out)
    A.write(A.out .. "/release-step-id.txt", tostring(step and step.id or "") .. "\n")
    if state.phase == "finishing" or not step then
        comment_queue("Чеклист релиза " .. tostring(state.version) .. " пройден. Оба PR одобрены. Публикацию релиза это задание не запускает.")
        state.phase = "finished"
        save_state(state)
        write_action({ "finished" })
        os.exit(0)
    end
    local kind = tostring(step.kind or "")
    A.write(A.out .. "/release-onfail.txt", tostring(step.onFail or "NikitaTheAlpaca") .. "\n")
    if kind == "jenkins" or kind == "tests" then
        local lines = { kind }
        for _, row in ipairs(job_lines(step)) do lines[#lines + 1] = row end
        write_action(lines)
        os.exit(0)
    end
    if kind == "cursor" then
        A.write(A.out .. "/release-step.md", "# " .. tostring(step.title) .. "\n\n" .. tostring(step.instruction or "") .. "\n")
        write_action({ "cursor", tostring(step.agent or "ksenia") })
        os.exit(0)
    end
    if kind == "approve" then
        A.write(A.out .. "/release-step.md", "# " .. tostring(step.title) .. "\n\n" .. tostring(step.instruction or "") .. "\n")
        local lines = { "approve" }
        if type(step.agents) == "table" then
            for _, id in ipairs(step.agents) do lines[#lines + 1] = tostring(id) end
        end
        if #lines == 1 then A.die("approve step has no agents") end
        write_action(lines)
        os.exit(0)
    end
    if kind == "ask" then
        local login = tostring(step.login or "")
        if login == "" then A.die("ask step has no login") end
        local text = "@" .. login .. " шаг «" .. tostring(step.title) .. "». "
            .. tostring(step.instruction or "")
        if login ~= OWNER then
            text = text .. " Когда закончишь, напиши @KseniaTheAlpaca. Если есть проблема, напиши @"
                .. OWNER .. " и Ксению как завершение не упоминай."
        end
        comment_queue(text)
        state.phase = "wait"
        state.waitFor = login
        state.askedAt = now()
        save_state(state)
        write_action({ "ask" })
        os.exit(0)
    end
    A.die("unknown step kind: " .. kind)
end

local function advance(state)
    state.step = (tonumber(state.step) or 1) + 1
    state.phase = "run"
    state.waitFor = ""
    state.askedAt = ""
    local steps = checklist()
    if state.step > #steps then state.phase = "finishing" end
    save_state(state)
end

local cmd = arg[1]
if cmd == "check" then
    for i, step in ipairs(checklist()) do
        print(i .. " " .. tostring(step.id) .. " " .. tostring(step.kind))
    end
    os.exit(0)
end

if cmd == "open" then
    local version = A.trim(arg[2] or "")
    if not version_ok(version) then A.die("Bad version: " .. version) end
    local branch = branch_of(version)
    local addins = addins_of(version)
    local existing = find_main(version)
    if not existing then
        ensure_branch(branch, "main", "Релиз " .. version)
        ensure_branch(addins, "addins", "Релиз " .. version .. ": компоненты")
        git_ok({ "git", "checkout", branch })
        local mainPr = create_pr(branch, "main", "Релиз " .. version, "Подготовка релиза " .. version .. ".\n")
        local addinsPr = create_pr(addins, "addins", "Релиз " .. version .. ": компоненты",
            "Компоненты релиза " .. version .. ". Основной PR: #" .. mainPr .. "\n")
        local state = {
            version = version,
            branch = branch,
            addinsBranch = addins,
            mainPr = tonumber(mainPr),
            addinsPr = tonumber(addinsPr),
            step = 1,
            phase = "run",
            waitFor = "",
            askedAt = "",
        }
        save_state(state)
        comment_queue("Начинаю релиз " .. version .. ". Чеклист в `service/release-checklist.json`, состояние — в описании этого PR. Компоненты: #" .. addinsPr .. ".")
        A.write(A.out .. "/pr.txt", mainPr)
        A.write(A.out .. "/release-open.txt", "open\n")
        print("OPEN " .. mainPr)
        os.exit(0)
    end
    git_ok({ "git", "fetch", "origin", branch })
    git_ok({ "git", "checkout", "-B", branch, "origin/" .. branch })
    local state = load_state(existing)
    save_state(state)
    A.write(A.out .. "/release-open.txt", "resume\n")
    print("RESUME " .. tostring(existing.number))
    os.exit(0)
end

if cmd == "next" then
    local version = A.trim(arg[2] or "")
    local pr = nil
    if version_ok(version) then
        pr = find_main(version)
    else
        pr = find_any()
    end
    if not pr then os.exit(2) end
    local state = load_state(pr)
    write_local(state)
    git_ok({ "git", "fetch", "origin", state.branch })
    git_ok({ "git", "checkout", "-B", state.branch, "origin/" .. state.branch })
    A.write(A.out .. "/pr.txt", tostring(state.mainPr))
    if state.phase == "finished" then os.exit(2) end
    if state.phase == "wait" or state.phase == "blocked" then
        if reply_ready(state) then
            if state.phase == "blocked" then
                state.phase = "run"
                state.waitFor = ""
                state.askedAt = ""
                save_state(state)
            else
                advance(state)
            end
        else
            os.exit(3)
        end
    end
    emit(state)
end

if cmd == "done" then
    local raw = A.read(A.out .. "/release-state.json")
    if not raw then A.die("release state is missing") end
    local state = A.decode(raw, "release-state")
    advance(state)
    print("STEP " .. tostring(state.step))
    os.exit(0)
end

if cmd == "block" then
    local raw = A.read(A.out .. "/release-state.json")
    if not raw then A.die("release state is missing") end
    local state = A.decode(raw, "release-state")
    state.phase = "blocked"
    state.waitFor = OWNER
    state.askedAt = now()
    save_state(state)
    print("BLOCKED")
    os.exit(0)
end

A.die("Unknown release command: " .. tostring(cmd))
