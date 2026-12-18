-- Only original issue comments can authorize server work. The actor comes from
-- GitHub, never from a quoted login, an issue description or Jenkins parameters.
return function(A)
    local M = {}
    function M.command(body)
        return type(body) == "string" and body:lower():match("^%s*@nikitathealpaca%s+/admin%f[%W]") ~= nil
    end
    function M.task(stamp, now)
        if not stamp or not M.command(stamp.body) or not A.ieq(stamp.login, "bayselonarrend")
            or stamp.ownerId ~= 105596284 or stamp.unedited ~= true or stamp.kind ~= "human"
            or not stamp.id:match("^[%w_%-]+$") or A.eyes(stamp, "NikitaTheAlpaca") then return nil end
        local at = A.timekey(stamp.at)
        if at < os.date("!%Y-%m-%dT%H:%M:%SZ", now - 86400) or at > os.date("!%Y-%m-%dT%H:%M:%SZ", now + 60) then return nil end
        local task = stamp.body:match("^%s*@%S+%s+/%a+%s+(.+)$")
        if not task or A.trim(task) == "" or #task > 8000 then return nil end
        return A.trim(task)
    end
    return M
end
