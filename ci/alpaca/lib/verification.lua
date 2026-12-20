-- Only fixed platform identifiers cross from issue text or MCP to GitLab CI.
return function(A)
    local V = {}
    local function detect(text)
        text = (text or ""):lower()
        if text:match("opi1cf?winru%f[^%w]") or text:match("opi1cf?winen%f[^%w]")
            or text:find("yaxunit",1,true) then return "server" end
    end

    function V.source()
        local hash, code = A.capture({"git","rev-parse","HEAD:src/ru/BSL"})
        if code == 0 then return A.trim(hash) end
    end

    function V.context(issue, history, directive)
        local platform, handoff = "none", nil
        if directive and A.ieq(directive.login,"bayselonarrend") then platform=detect(directive.body) or platform end
        if issue and issue.author and A.ieq(issue.author.login,"bayselonarrend") then
            platform = detect((issue.title or "") .. "\n" .. (issue.body or "")) or platform
        end
        for _, row in ipairs(history) do
            if row.role == "owner" then platform = detect(row.body) or platform end
            if issue and A.ieq(row.author, "VitalyTheAlpaca") and (not handoff or row.at > handoff.at) then
                local raw = row.body:match("<!%-%- alpaca%-handoff: ([^\r\n]+) %-%->")
                if raw and #raw < 2048 then
                    local ok, value = pcall(A.json.decode,raw)
                    if ok and type(value) == "table" and value.issue == issue.number
                        and (value.outcome == "pass" or value.outcome == "fail") then
                        handoff = { at=row.at, outcome=value.outcome, light=value.light == true,
                            source=value.source,
                            platform=value.platform == "server" and "server" or "none", build=tonumber(value.build),
                            tests=type(value.tests)=="string" and A.clip(value.tests,1000) or "" }
                    end
                end
            end
        end
        if handoff then
            if handoff.platform == "server" then platform = "server" end
            handoff.current = type(handoff.source) == "string" and handoff.source == V.source()
            handoff.source = nil
        end
        return { platform=platform, previous=handoff }
    end
    -- Only act on this plan when Polina is about to pass the issue to review.
    function V.before_review(context)
        local previous = context.previous
        if context.platform == "server" and not (previous and previous.current
            and previous.platform == "server" and previous.outcome == "pass") then
            return "retest"
        end
        if previous and previous.light then return previous.current and "finish" or "retest" end
        return "none"
    end
    return V
end
