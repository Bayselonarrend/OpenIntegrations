-- Release checklist driver. State lives in the release issue body.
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

local function write_action(lines)
    A.mkdirs(A.out)
    A.write(A.out .. "/release-next.txt", table.concat(lines, "\n") .. "\n")
end

local function run_ok(args)
    local code = A.run(args)
    if code ~= 0 then A.die(table.concat(args, " ") .. " failed with " .. tostring(code)) end
end

local function current_head()
    local text, code = A.capture({ "git", "rev-parse", "HEAD" })
    if code ~= 0 then A.die("git rev-parse HEAD failed") end
    return A.trim(text)
end

local function step_at(state)
    local steps = checklist()
    local index = tonumber(state.step) or 1
    return steps, index, steps[index]
end

local function workspace_branch(state)
    local _, _, step = step_at(state)
    local kind = step and tostring(step.branch or "main") or "main"
    if kind == "release" then
        local branch = tostring(state.branch or "")
        if not branch:match("^release/%d+%.%d+%.%d+$") then A.die("Release branch is missing") end
        return branch
    end
    return "main"
end

local function write_local(state)
    A.mkdirs(A.out)
    local issue = tonumber(state.issue) or 0
    local pr = tonumber(state.mainPr) or 0
    A.write(A.out .. "/release-issue.txt", tostring(issue) .. "\n")
    A.write(A.out .. "/release-state.json", A.json.encode(state) .. "\n")
    A.write(A.out .. "/release-branch.txt", workspace_branch(state) .. "\naddins\n")
    if pr > 0 then
        A.write(A.out .. "/pr.txt", tostring(pr) .. "\n")
        A.write(A.out .. "/release-prs.txt", tostring(pr) .. "\n")
    else
        os.remove(A.out .. "/pr.txt")
        A.write(A.out .. "/release-prs.txt", "")
    end
end

local function parse_state(body)
    body = tostring(body or "")
    local at = body:find(BEGIN, 1, true)
    if not at then return nil end
    local finish = body:find(END, at + #BEGIN, 1, true)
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
    local finish = body:find(END, at + #BEGIN, 1, true)
    if not finish then return body .. "\n" .. blob .. "\n" end
    return body:sub(1, at - 1) .. blob .. body:sub(finish + #END)
end

local function issue_view(number, comments)
    local fields = "number,body,state"
    if comments then fields = fields .. ",comments" end
    return A.json_out({
        "gh", "issue", "view", tostring(number), "--repo", A.repo, "--json", fields,
    }, "gh issue view")
end

local function save_state(state)
    if not tonumber(state.issue) then A.die("Release issue is missing") end
    local view = issue_view(state.issue, false)
    local file = A.out .. "/release-body.md"
    write_local(state)
    A.write(file, render_body(view.body, state))
    run_ok({ "gh", "issue", "edit", tostring(state.issue), "--repo", A.repo, "--body-file", file })
end

local function load_state(row)
    local state = parse_state(row.body)
    if not state then A.die("Issue " .. tostring(row.number) .. " has no release state") end
    state.issue = tonumber(row.number)
    return state
end

local function list_issues()
    return A.json_out({
        "gh", "issue", "list", "--repo", A.repo, "--state", "open", "--limit", "100",
        "--json", "number,title,body",
    }, "gh issue list") or {}
end

local function find_issue(version)
    for _, row in ipairs(list_issues()) do
        local state = type(row) == "table" and parse_state(row.body) or nil
        if state and tostring(state.version) == tostring(version) then return row end
    end
    return nil
end

local function find_any()
    local found = nil
    local foundNumber = 0
    for _, row in ipairs(list_issues()) do
        local state = type(row) == "table" and parse_state(row.body) or nil
        local number = type(row) == "table" and tonumber(row.number) or 0
        if state and state.phase ~= "finished" and state.phase ~= "cancelled" and number > foundNumber then
            found = row
            foundNumber = number
        end
    end
    return found
end

local function list_prs()
    return A.json_out({
        "gh", "pr", "list", "--repo", A.repo, "--state", "open", "--limit", "100",
        "--json", "number,headRefName,baseRefName",
    }, "gh pr list") or {}
end

local function pr_view(number, fields)
    return A.json_out({
        "gh", "pr", "view", tostring(number), "--repo", A.repo, "--json", fields,
    }, "gh pr view")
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
    return tostring(body or ""):lower():find("@" .. tostring(login):lower(), 1, true) ~= nil
end

local function is_stop(body)
    local text = tostring(body or ""):lower()
    return text:find("стоп", 1, true) or text:find("нельзя", 1, true) or text:find("останови", 1, true)
end

local function reply_status(state)
    local view = issue_view(state.issue, true)
    local comments = type(view.comments) == "table" and view.comments or {}
    local login = tostring(state.waitFor or "")
    local replyTo = tostring(state.replyTo or "KseniaTheAlpaca")
    local asked = tostring(state.askedAt or "")
    local latest = nil
    for _, item in ipairs(comments) do
        if type(item) == "table" then
            local who = ""
            if type(item.author) == "table" and item.author.login then who = tostring(item.author.login) end
            local at = tostring(item.createdAt or "")
            local body = tostring(item.body or "")
            if who == login and at > asked and mentions(body, replyTo) then
                if not latest or at > latest.at then latest = { at = at, body = body } end
            end
        end
    end
    if not latest then return false end
    if is_stop(latest.body) then return "stop" end
    if login ~= OWNER and mentions(latest.body, OWNER) then return false end
    return true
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

local function emit(state)
    local _, _, step = step_at(state)
    A.mkdirs(A.out)
    A.write(A.out .. "/release-step-id.txt", tostring(step and step.id or "") .. "\n")
    if state.phase == "finishing" or not step then
        comment_queue("Релиз " .. tostring(state.version) .. " опубликован и проверен. Релизный PR влит в main.")
        state.phase = "finished"
        save_state(state)
        write_action({ "finished" })
        os.exit(0)
    end

    write_local(state)
    if step.expectHead and current_head() ~= tostring(state[step.expectHead] or "") then
        A.die("Unexpected HEAD at step " .. tostring(step.id) .. "; expected " .. tostring(state[step.expectHead]))
    end
    if step.pinHead then
        state[step.pinHead] = current_head()
        save_state(state)
    end

    local kind = tostring(step.kind or "")
    A.write(A.out .. "/release-onfail.txt", tostring(step.onFail or "NikitaTheAlpaca") .. "\n")
    if kind == "jenkins" or kind == "tests" or kind == "publish" then
        local lines = { kind }
        for _, row in ipairs(job_lines(step)) do lines[#lines + 1] = row end
        write_action(lines)
        os.exit(0)
    end
    if kind == "agent" or kind == "gate" then
        A.write(A.out .. "/release-step.md", "# " .. tostring(step.title) .. "\n\n" .. tostring(step.instruction or "") .. "\n")
        write_action({ kind, tostring(step.agent or "ksenia") })
        os.exit(0)
    end
    if kind == "open" or kind == "merge" then
        write_action({ kind })
        os.exit(0)
    end
    if kind == "ask" then
        local login = tostring(step.login or "")
        if login == "" then A.die("ask step has no login") end
        local replyTo = tostring(step.replyTo or "KseniaTheAlpaca")
        local text = "@" .. login .. " шаг «" .. tostring(step.title) .. "». "
            .. tostring(step.instruction or "")
        if login ~= OWNER then
            text = text .. " Когда закончишь, напиши @" .. replyTo .. ". Если есть проблема, напиши @"
                .. OWNER .. " и @" .. replyTo .. " как завершение не упоминай."
        end
        comment_queue(text)
        state.phase = "wait"
        state.waitFor = login
        state.replyTo = replyTo
        state.askedAt = now()
        save_state(state)
        write_action({ "ask" })
        os.exit(0)
    end
    A.die("unknown step kind: " .. kind)
end

local function advance(state)
    local steps = checklist()
    local index = tonumber(state.step) or 1
    local step = steps[index]
    if step and step.pinHeadAfter then state[step.pinHeadAfter] = current_head() end
    state.step = index + 1
    state.phase = "run"
    state.waitFor = ""
    state.replyTo = ""
    state.askedAt = ""
    if state.step > #steps then state.phase = "finishing" end
    save_state(state)
end

local function preflight(version)
    local config = A.decode(A.read("ci/config.json"), "ci/config.json")
    local configured = config.primary and config.primary.value and config.primary.value.version
        and config.primary.value.version.value
    if tostring(configured or "") ~= version then
        A.die("ci/config.json primary.version is " .. tostring(configured) .. ", expected " .. version)
    end

    local releases = A.decode(A.read("service/releases.json"), "service/releases.json")
    local current = type(releases) == "table" and releases[1] or nil
    if not current or tostring(current.version) ~= version then
        A.die("The first service/releases.json entry must be " .. version)
    end
    if A.trim(current.summary_ru) == "" or A.trim(current.summary_en) == "" then
        A.die("Release summaries are empty")
    end
    if type(current.changes) ~= "table" or #current.changes == 0 then A.die("Release changes are empty") end
    if not A.isfile(tostring(current.image or "")) then A.die("Release image not found") end
    for _, change in ipairs(current.changes) do
        if A.trim(change.description_ru) == "" or A.trim(change.description_en) == "" then
            A.die("A release change has an empty translation")
        end
        if not A.isfile(tostring(change.icon or "")) then
            A.die("Release icon not found: " .. tostring(change.icon))
        end
    end

    local text = A.capture({
        "gh", "api", "--include", "repos/" .. A.repo .. "/releases/tags/" .. version,
    })
    local status = nil
    for _, line in ipairs(A.lines(text)) do
        status = line:match("^HTTP/%S+%s+(%d%d%d)") or status
    end
    if status == "200" then A.die("Release " .. version .. " already exists") end
    if status ~= "404" then A.die("Could not check the release tag; HTTP " .. tostring(status)) end
end

local function create_issue(state)
    local payload = A.out .. "/release-issue.json"
    A.write(payload, A.json.encode({
        title = "Релиз " .. tostring(state.version),
        body = render_body("Подготовка и публикация релиза " .. tostring(state.version) .. ".\n", state),
    }))
    local text, code = A.capture({
        "gh", "api", "--method", "POST", "repos/" .. A.repo .. "/issues", "--input", payload,
    })
    if code ~= 0 then A.die("gh issue create failed with " .. tostring(code)) end
    local created = A.decode(text, "gh issue create")
    if not created or not created.number then A.die("Release issue was not created") end
    return tonumber(created.number)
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

local function has_branch(name)
    local text, code = A.capture({ "git", "ls-remote", "--heads", "origin", "refs/heads/" .. name })
    if code ~= 0 then A.die("git ls-remote failed") end
    return A.trim(text) ~= ""
end

local function ensure_branch(name, from, message)
    run_ok({ "git", "fetch", "origin", from })
    if has_branch(name) then
        run_ok({ "git", "checkout", "-B", name, "origin/" .. name })
        return
    end
    run_ok({ "git", "checkout", "-B", name, "origin/" .. from })
    empty_commit(message)
    run_ok({ "git", "push", "-u", "origin", "HEAD:" .. name })
end

local function create_pr(head, title, body)
    local existing = nil
    for _, pr in ipairs(list_prs()) do
        if type(pr) == "table" and pr.headRefName == head and pr.baseRefName == "main" then
            existing = tonumber(pr.number)
        end
    end
    if existing then return existing end
    local payload = A.out .. "/release-pr.json"
    A.write(payload, A.json.encode({ title = title, head = head, base = "main", body = body, draft = true }))
    local text, code = A.capture({
        "gh", "api", "--method", "POST", "repos/" .. A.repo .. "/pulls", "--input", payload,
    })
    if code ~= 0 then A.die("gh pr create failed with " .. tostring(code)) end
    local created = A.decode(text, "gh pr create")
    if not created or not created.number then A.die("Release pull request was not created") end
    return tonumber(created.number)
end

local cmd = arg[1]
if cmd == "check" then
    local known = { jenkins = true, tests = true, agent = true, gate = true, ask = true, open = true, merge = true, publish = true }
    local ids = {}
    for i, step in ipairs(checklist()) do
        if not tostring(step.id or ""):match("^[%w%-_]+$") then A.die("Bad step id at " .. tostring(i)) end
        if ids[step.id] then A.die("Duplicate step id: " .. tostring(step.id)) end
        ids[step.id] = true
        if not known[step.kind] then A.die("Unknown step kind at " .. tostring(step.id)) end
        if step.branch and step.branch ~= "main" and step.branch ~= "release" then A.die("Bad branch at " .. step.id) end
        if step.kind == "ask" and not tostring(step.login or ""):match("^[%w%-]+$") then A.die("Bad ask login at " .. step.id) end
        if (step.kind == "agent" or step.kind == "gate") and not tostring(step.agent or ""):match("^[%w%-]+$") then
            A.die("Bad agent at " .. step.id)
        end
        if step.kind == "jenkins" or step.kind == "tests" or step.kind == "publish" then job_lines(step) end
        if step.kind == "publish" and step.job ~= "Publish" then A.die("Publish step must use the Publish job") end
        print(i .. " " .. tostring(step.id) .. " " .. tostring(step.kind))
    end
    os.exit(0)
end

if cmd == "open" then
    local version = A.trim(arg[2] or "")
    if not version_ok(version) then A.die("Bad version: " .. version) end
    local existing = find_issue(version)
    if existing then
        local state = load_state(existing)
        if tonumber(state.step) == 1 then preflight(version) end
        save_state(state)
        A.write(A.out .. "/release-open.txt", "resume\n")
        print("RESUME " .. tostring(state.issue))
        os.exit(0)
    end
    local active = find_any()
    if active then A.die("Another release is already active: issue " .. tostring(active.number)) end
    preflight(version)
    local state = {
        version = version,
        issue = 0,
        branch = "",
        mainPr = 0,
        addinsBranch = "addins",
        step = 1,
        phase = "run",
        waitFor = "",
        replyTo = "",
        askedAt = "",
    }
    state.issue = create_issue(state)
    save_state(state)
    comment_queue("Начинаю релиз " .. version .. ". Чеклист в `service/release-checklist.json`, состояние — в описании этого issue.")
    A.write(A.out .. "/release-open.txt", "open\n")
    print("OPEN " .. tostring(state.issue))
    os.exit(0)
end

if cmd == "ready" then
    local row = find_any()
    if not row then os.exit(2) end
    local state = load_state(row)
    if state.phase ~= "wait" and state.phase ~= "blocked" then os.exit(3) end
    if not reply_status(state) then os.exit(3) end
    write_local(state)
    A.write(A.out .. "/release-version.txt", tostring(state.version) .. "\n")
    print("READY " .. tostring(state.issue) .. " " .. tostring(state.version))
    os.exit(0)
end

if cmd == "next" then
    local version = A.trim(arg[2] or "")
    local row = version_ok(version) and find_issue(version) or find_any()
    if not row then os.exit(2) end
    local state = load_state(row)
    write_local(state)
    if state.phase == "finished" or state.phase == "cancelled" then os.exit(2) end
    if state.phase == "wait" or state.phase == "blocked" then
        local reply = reply_status(state)
        if reply == "stop" then
            state.phase = "cancelled"
            save_state(state)
            comment_queue("Релиз " .. tostring(state.version) .. " остановлен владельцем.")
            write_action({ "cancelled" })
            os.exit(0)
        end
        if not reply and not (state.phase == "blocked" and version_ok(version)) then os.exit(3) end
        if state.phase == "blocked" then
            state.phase = "run"
            state.waitFor = ""
            state.replyTo = ""
            state.askedAt = ""
            save_state(state)
        else
            advance(state)
        end
    end
    local branch = workspace_branch(state)
    run_ok({ "git", "fetch", "origin", branch })
    run_ok({ "git", "checkout", "-B", branch, "origin/" .. branch })
    write_local(state)
    emit(state)
end

if cmd == "open-pr" then
    local state = A.decode(A.read(A.out .. "/release-state.json"), "release-state")
    local branch = branch_of(state.version)
    ensure_branch(branch, "main", "Релиз " .. tostring(state.version))
    state.branch = branch
    state.mainPr = create_pr(branch, "Релиз " .. tostring(state.version),
        "Подготовка релиза " .. tostring(state.version) .. ". Release issue: #" .. tostring(state.issue) .. "\n")
    save_state(state)
    comment_queue("Создана ветка `" .. branch .. "` и PR #" .. tostring(state.mainPr) .. ".")
    print("PR " .. tostring(state.mainPr))
    os.exit(0)
end

if cmd == "merge" then
    local state = A.decode(A.read(A.out .. "/release-state.json"), "release-state")
    local pr = pr_view(state.mainPr, "number,state,isDraft,headRefOid,mergeCommit")
    local expected = tostring(state.releaseSha or "")
    if expected == "" then A.die("Approved release SHA is missing") end
    if tostring(pr.headRefOid or "") ~= expected then
        A.die("Release branch changed after the owner confirmation")
    end
    if pr.state ~= "MERGED" then
        if pr.isDraft then run_ok({ "gh", "pr", "ready", tostring(state.mainPr), "--repo", A.repo }) end
        run_ok({ "gh", "pr", "merge", tostring(state.mainPr), "--repo", A.repo, "--merge", "--delete-branch" })
    end
    local merged = pr_view(state.mainPr, "state,mergeCommit")
    if merged.state ~= "MERGED" then A.die("Release PR is not merged") end
    if type(merged.mergeCommit) ~= "table" or not merged.mergeCommit.oid then A.die("Merge commit is missing") end
    state.mergedSha = tostring(merged.mergeCommit.oid)
    save_state(state)
    comment_queue("PR #" .. tostring(state.mainPr) .. " влит в main: `" .. state.mergedSha .. "`.")
    print("MERGED " .. state.mergedSha)
    os.exit(0)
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
    state.replyTo = "KseniaTheAlpaca"
    state.askedAt = now()
    save_state(state)
    print("BLOCKED")
    os.exit(0)
end

if cmd == "close" then
    local state = A.decode(A.read(A.out .. "/release-state.json"), "release-state")
    local view = issue_view(state.issue, false)
    if view.state == "OPEN" then run_ok({ "gh", "issue", "close", tostring(state.issue), "--repo", A.repo }) end
    os.exit(0)
end

A.die("Unknown release command: " .. tostring(cmd))
