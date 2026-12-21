-- One atomic decision per model attempt. Only the launcher materializes
-- validated fields for the existing post-session GitLab CI steps.
return function(A)
    local R = {}
    local C = dofile(A.lib .. "/changes.lua")(A)
    local roles = { edit = "vitaly", confirm = "polina", review = "ruslan", analyze = "ksenia",
        pipelines = "nikita", maintenance = "nikita", ["pick-tests"] = "vitaly", ["explain-build"] = "vitaly" }
    local decisions = {
        maintenance = {},
        edit = { "commit_message", "answer", "request_tests", "request_yaxunit", "open_pr", "say" },
        confirm = { "commit_message", "test_job", "request_yaxunit", "open_pr", "say" },
        analyze = { "commit_message", "approve", "open_pr", "say" },
        review = { "approve", "say", "open_pr" },
        pipelines = { "commit_message", "open_pr", "say" },
        release = { "commit_message", "approve", "say" },
        ["pick-tests"] = { "test_job" }, ["judge-tests"] = { "say" },
        ["explain-build"] = { "say" }, ["translate-dict"] = { "dictionary_apply" },
    }
    for _,mode in ipairs({"edit","confirm","review","analyze","pipelines"}) do
        table.insert(decisions[mode],"wait_for_human")
    end
    local fields = { wait_for_human = "wait-for-human.txt", request_yaxunit = "yaxunit.txt", commit_message = "commit-msg.txt", answer = "answer.md", test_job = "test-job.txt",
        request_tests = "run-tests.txt", open_pr = "open-pr.txt", say = "comment.md", approve = "comment.md" }

    function R.permits(agent, mode, name)
        if not decisions[mode] or not agent or agent == "" then return false end
        if roles[mode] and roles[mode] ~= agent then return false end
        if mode == "release" and agent ~= "ksenia" and agent ~= "nikita" then return false end
        if (mode == "translate-dict" or mode == "judge-tests") and agent ~= "vitaly" and agent ~= "polina" then return false end
        for _, action in ipairs(decisions[mode]) do if name == action then return true end end
        if fields[name] or name == "dictionary_apply" then return false end
        if mode == "translate-dict" then return name == "dictionary_lookup" end
        if mode == "pick-tests" then return name == "task_context" or name == "git_diff" or name == "find_text" end
        if name == "probe_http_echo" or name=="compare_failures" then return agent=="polina" and mode=="confirm" end
        if name == "test_failures" then return mode == "judge-tests" or mode == "explain-build" or mode == "release" end
        if name == "build_addin" or name == "run_os" or name == "run_test" or name == "convert_ru_os" then
            return mode == "edit" or mode == "confirm"
        end
        return true
    end

    function R.path(id)
        assert(id and id:match("^[%w_%-]+$"), "missing session id")
        return A.out .. "/sessions/" .. id
    end

    function R.read(id)
        local raw = A.read(R.path(id) .. "/result.json")
        if not raw then return nil end
        local r = A.json.decode(raw)
        assert(r.id == id and type(r.actions) == "table", "invalid session result")
        return r
    end

    function R.record(action, value, audience)
        local id = A.session("ALPACA_RUN")
        local r = R.read(id) or { id = id, mode = A.session("ALPACA_MODE"), agent = A.session("ALPACA_AGENT"),
            head = A.session("ALPACA_HEAD"), actions = {} }
        assert(R.permits(r.agent, r.mode, action) and fields[action], "invalid decision")
        assert(not r.actions.wait_for_human, "session already paused")
        if action=="wait_for_human" then r.actions,r.audience={},nil end
        if action == "say" or action == "approve" then r.actions.say, r.actions.approve = nil, nil end
        if action == "say" then
            assert(not audience or audience=="user" or audience=="team", "invalid audience")
            r.audience = A.read(A.out.."/triage.txt")=="team" and "team" or audience
        end
        r.actions[action] = value
        A.atomic(R.path(id) .. "/result.json", A.json.encode(r))
    end

    -- Discard direct writes to this mode's legacy files. Other modes may
    -- still need earlier choices, e.g. run-tests.txt after picking a job.
    function R.clear(mode)
        for _, key in ipairs(assert(decisions[mode], "unknown mode")) do
            local name = fields[key]
            if name then
                local file = A.out .. "/" .. name
                if A.isfile(file) then assert(os.remove(file)) end
            end
            if key == "say" then
                for _, flag in ipairs({"say-queued.txt", "verdict.txt", "issue-reply.md"}) do
                    local file = A.out .. "/" .. flag
                    if A.isfile(file) then assert(os.remove(file)) end
                end
            end
        end
    end

    function R.complete(mode, r)
        local a = r and r.actions or {}
        if a.wait_for_human then return true end
        if mode == "pick-tests" then return a.test_job ~= nil end
        if mode == "confirm" then return a.test_job ~= nil or a.say ~= nil or a.request_yaxunit ~= nil end
        if mode == "edit" or mode == "translate-dict" or mode == "maintenance" then return true end
        return a.say ~= nil or a.approve ~= nil
    end

    function R.export(id, agent, mode, head, success)
        local r = R.read(id)
        if not r then return false end
        assert(r.agent == agent and r.mode == mode and r.head == head, "stale session result")
        local actions = r.actions
        assert(not (actions.say and actions.approve), "conflicting verdicts")
        for key, text in pairs(actions) do
            assert(not actions.wait_for_human or key=="wait_for_human","conflicting pause")
            assert(fields[key] and R.permits(agent, mode, key), "unexpected decision")
            assert(type(text) == "string" and A.trim(text) ~= "" and #text <= 30100, "invalid text")
            if key == "test_job" then assert(C.valid_job(A.trim(text)), "invalid job") end
            if key == "request_yaxunit" then assert(A.trim(text) == "server", "invalid platform") end
            if key == "open_pr" or key == "request_tests" then assert(A.trim(text) == "yes", "invalid flag") end
        end
        for key, text in pairs(actions) do
            if success or key == "say" or (mode == "pick-tests" and key == "test_job") then
                A.atomic(A.out .. "/" .. fields[key], text)
                -- Bind the audience to this exact answer. Later stages reuse
                -- comment.md for private diagnostics, logs and handoffs.
                if success and key=="say" and (mode=="edit" or mode=="analyze" or mode=="confirm" or mode=="pipelines")
                    and r.audience~="team" and not A.mentions_agent(text) then
                    A.atomic(A.out .. "/issue-reply.md",text)
                end
                if key == "say" or key == "approve" then
                    local verdict
                    if key == "approve" then verdict = mode == "analyze" and "accept" or "approve"
                    elseif mode == "review" then verdict = "changes"
                    elseif mode == "analyze" then verdict = "talk" end
                    if verdict then A.atomic(A.out .. "/verdict.txt", verdict .. "\n") end
                    A.atomic(A.out .. "/say-queued.txt", "1\n")
                end
            end
        end
        return true
    end
    return R
end
