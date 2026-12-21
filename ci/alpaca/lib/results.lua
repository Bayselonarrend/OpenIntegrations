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

    local primary={edit=true,confirm=true,review=true,analyze=true,pipelines=true}
    function R.permits(agent, mode, name)
        if not decisions[mode] or not agent or agent == "" then return false end
        if roles[mode] and roles[mode] ~= agent then return false end
        if name=="handoff" then return primary[mode]==true end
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

    local function recipient(agent,mode,id)
        if not R.permits(agent,mode,"handoff") or id==agent then return end
        for _,peer in ipairs(A.agents()) do
            if peer.id==id and A.reacts(peer,A.agent(agent).login) then return peer end
        end
    end

    function R.record(action, value, audience, completed, nextAgent)
        local id = A.session("ALPACA_RUN")
        local r = R.read(id) or { id = id, mode = A.session("ALPACA_MODE"), agent = A.session("ALPACA_AGENT"),
            head = A.session("ALPACA_HEAD"), actions = {} }
        assert(R.permits(r.agent, r.mode, action) and fields[action], "invalid decision")
        assert(not r.actions.wait_for_human, "session already paused")
        if action=="wait_for_human" then r.actions={} end
        if action=="wait_for_human" or action=="approve" then r.messages,r.audience=nil,nil end
        if action == "say" or action == "approve" then r.actions.say, r.actions.approve = nil, nil end
        if action == "say" then
            assert(not audience or audience=="user" or audience=="team", "invalid audience")
            r.audience = A.read(A.out.."/triage.txt")=="team" and "team" or audience
            if nextAgent then
                assert(recipient(r.agent,r.mode,nextAgent) and audience=="team" and not completed
                    and not value:find("@",1,true),"Недопустимая передача агенту")
            end
            if primary[r.mode] then
                r.messages=r.messages or {}
                local target=(r.audience=="team" or r.mode=="review") and "discussion" or "issue"
                for _,m in ipairs(r.messages) do
                    if m.text==value and m.target==target and m.next_agent==nextAgent then return end
                    if nextAgent or m.next_agent then
                        assert(not (nextAgent and m.next_agent) and not completed and not m.completed
                            and not A.mentions_agent(value) and not A.mentions_agent(m.text),
                            "Уже указан исполнитель или завершение задачи")
                    end
                end
                table.insert(r.messages,{text=value,target=target,completed=completed==true or nil,next_agent=nextAgent})
            end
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
                for _, flag in ipairs({"say-queued.txt", "verdict.txt", "issue-reply.md","messages.json"}) do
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
                if success and key=="say" and r.messages then
                    local parts={}
                    local routed,other=false,false
                    for i,m in ipairs(r.messages) do
                        assert(type(m.text)=="string" and A.trim(m.text)~="" and #m.text<=30100,"invalid queued text")
                        assert(m.target=="issue" or m.target=="internal" or m.target=="discussion","invalid audience")
                        if m.next_agent then
                            local peer=assert(recipient(agent,mode,m.next_agent),"invalid handoff recipient")
                            assert(not routed and not m.completed and m.target=="discussion"
                                and not m.text:find("@",1,true),"invalid handoff")
                            routed=true
                            m.text=A.trim(m.text).."\n\n@"..peer.login.."\n"
                        elseif m.completed or A.mentions_agent(m.text) then other=true end
                        if A.read(A.out.."/triage.txt")=="team" then m.target="internal"
                        elseif mode=="review" or A.mentions_agent(m.text) then m.target="discussion" end
                        parts[i]=m.text
                    end
                    assert(not (routed and other),"conflicting handoff")
                    assert(#parts>0,"empty queue")
                    -- Legacy checks need to see every mention. Publish only the individual entries.
                    text=table.concat(parts,"\n\n")
                    A.atomic(A.out.."/messages.json",A.json.encode(r.messages))
                end
                A.atomic(A.out .. "/" .. fields[key], text)
                -- Bind the audience to this exact answer. Later stages reuse
                -- comment.md for private diagnostics, logs and handoffs.
                if success and key=="say" and (mode=="edit" or mode=="analyze" or mode=="confirm" or mode=="pipelines")
                    and (not r.messages or #r.messages==1) and r.audience~="team" and not A.mentions_agent(text) then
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
