return function(A, home)
    local U = {}
    local dir = home .. "/alpaca"
    local function cache(instance)
        assert(instance:match("^[%w_.%-]+$"), "bad provider id")
        return dir .. "/quota-" .. instance .. ".txt"
    end

    function U.blocked(instance)
        return (tonumber(A.read(cache(instance))) or 0) > os.time()
    end

    function U.cooldown(message)
        local text = tostring(message or ""):lower()
        if text:find("cursor agent sdk agent.create failed", 1, true) then return 300 end
        if text:find("weekly credits", 1, true) then
            local days, hours = text:match("reset in (%d+) days? and (%d+) hours?")
            if days then return math.min(604800, math.max(3600, tonumber(days)*86400 + tonumber(hours)*3600)) end
        end
        if text:find("weekly credits", 1, true)
            or text:find("5-hour usage limit", 1, true)
            or text:find("out of usage", 1, true) then
            -- Probe at least hourly. Do not confuse turn limits with account quotas.
            return 3600
        end
    end

    function U.update(instance, result)
        local seconds = U.cooldown(result.error)
        local path = cache(instance)
        local retry = path .. ".retry"
        if seconds == 300 then
            local failures = math.min(5, (tonumber(A.read(retry)) or 0) + 1)
            seconds = math.min(3600, seconds * 2^(failures - 1))
            A.atomic(retry, tostring(failures))
        elseif result.status == "completed" and (tonumber(A.read(retry)) or 0) > 0 then
            A.atomic(retry, "0")
        end
        if seconds then A.atomic(path, tostring(os.time() + seconds)) end
        return seconds
    end

    function U.log(instance, result, row)
        result = result or {}
        row.provider = instance
        row.status = result.status or "unknown"
        row.cooldown = U.update(instance, result)
        local usage = result.usage or result.tokenUsage
        if type(usage) == "table" then
            row.input = tonumber(usage.inputTokens or usage.input_tokens)
            row.output = tonumber(usage.outputTokens or usage.output_tokens)
            row.cached = tonumber(usage.cachedInputTokens or usage.cacheReadInputTokens or usage.cached_tokens)
            row.reasoning = tonumber(usage.reasoningTokens or usage.reasoning_tokens)
        end
        row.build = A.env("BUILD_NUMBER")
        row.issue = A.env("ALPACA_ISSUE")
        local line = A.json.encode(row)
        local f = assert(io.open(A.out .. "/metrics.jsonl", "ab"))
        f:write(line, "\n")
        f:close()
        local build = A.env("BUILD_NUMBER")
        local scope = A.env("ALPACA_REASON") == "release" and "release" or row.agent
        if build:match("^%d+$") and scope and scope:match("^%w+$") then
            local path = dir .. "/sessions/" .. scope .. "-" .. build .. ".jsonl"
            A.atomic(path, (A.read(path) or "") .. line .. "\n")
        end
        print("Alpaca metrics " .. line)
        io.stdout:flush()
    end
    return U
end
