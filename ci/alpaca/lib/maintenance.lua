-- Only original issue comments can authorize server work. The actor comes from
-- GitLab, never from a quoted login, an issue description or GitLab CI parameters.
return function(A)
    local M = {}
    function M.directive(stamps,agent)
        if stamps.waiting and agent.id=="nikita" then
            for i=#stamps,1,-1 do
                local s=stamps[i]
                if s==stamps.waiting then break end
                if s.nativeIssue and s.ownerId==1 and A.mentioned(agent,s.body) then
                    if M.command(s.body) then return s end
                    break
                end
            end
        end
        return A.latest_directive(stamps,agent)
    end
    function M.command(body)
        return type(body) == "string" and body:lower():match("^%s*@nikitathealpaca%s+/admin%f[%W]") ~= nil
    end
    function M.task(stamp, now)
        if not stamp or not M.command(stamp.body) or not A.ieq(stamp.login, "bayselonarrend")
            or stamp.ownerId ~= 1 or stamp.unedited ~= true or stamp.kind ~= "human"
            or not stamp.id:match("^[%w_%-]+$") or A.eyes(stamp, "NikitaTheAlpaca") then return nil end
        local at = A.timekey(stamp.at)
        if at < os.date("!%Y-%m-%dT%H:%M:%SZ", now - 86400) or at > os.date("!%Y-%m-%dT%H:%M:%SZ", now + 60) then return nil end
        local task = stamp.body:match("^%s*@%S+%s+/%a+%s+(.+)$")
        if not task or A.trim(task) == "" or #task > 8000 then return nil end
        return A.trim(task)
    end
    return M
end
