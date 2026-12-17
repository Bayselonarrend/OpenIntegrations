-- Shared contract. Never accept a path, URL or a Jenkins query from an MCP client.
return function(A)
    local M = {}
    local jobs = { BigFloppa=true, Publish=true, ["OpiBuild/OpiMain"]=true,
        ["OpiBuild/OpiRelease"]=true, ["OpiDocs/OpiDocsTestRu"]=true, ["OpiDocs/OpiDocsTestEn"]=true }
    for _, name in ipairs({"Work","Test","Review","Analyze","Pipelines","Release"}) do
        local owner = ({Work="Vitaly",Test="Polina",Review="Ruslan",Analyze="Ksenia",Pipelines="Nikita",Release="Ksenia"})[name]
        jobs["Alpaca/" .. owner .. "/Alpaca" .. name] = true
    end
    for _, kind in ipairs({"1c","1cf","Os","Cli"}) do
        for _, osname in ipairs({"Win","Rpm","Deb"}) do
            for _, lang in ipairs({"Ru","En"}) do
                jobs["OPITest/OpiFullTest/Opi" .. kind .. osname .. lang] = true
            end
        end
    end
    function M.valid(job, number)
        if type(job) ~= "string" or #job > 128 or not tostring(number):match("^[1-9]%d*$")
            or #tostring(number) > 9 then return false end
        if jobs[job] then return true end
        local leaf = job:match("^OPITest/OpiSplitTests/[%w_]+/(Opi%w+)$")
        return leaf ~= nil and jobs["OPITest/OpiFullTest/" .. leaf] == true
    end

    function M.references(...)
        local found, seen = {}, {}
        for _, body in ipairs({...}) do
            local s = body:gsub("/job/", "/"):gsub("№", "#"):gsub("[`*]", "")
            for job, n in s:gmatch("%f[%w_/]([%w_/]+)[%s#/]+(%d+)%f[^%d]") do
                job = job:gsub("/+$", "")
                job = job:match("(OPITest/.*)$") or job:match("(Alpaca/.*)$") or job:match("(OpiBuild/.*)$")
                    or job:match("(OpiDocs/.*)$") or job:match("(OpiFullTest/.*)$") or job:match("(OpiSplitTests/.*)$") or job
                if job:match("^OpiFullTest/") or job:match("^OpiSplitTests/") then job = "OPITest/" .. job end
                local key = job .. "#" .. n
                if M.valid(job,n) and not seen[key] then
                    found[#found+1], seen[key] = key, true
                    if #found == 4 then return found end
                end
            end
        end
        return found
    end

    -- Only project test identifiers, source locations and fixed diagnostic categories
    -- cross the controller boundary. No arbitrary messages, expected/actual data or URLs.
    local signs = {
        {"Поле объекта недоступно для записи","read-only property"},
        {"Индекс находится за границами","index out of bounds"},
        {"Значение не является значением объектного типа","not an object"},
        {"ТипОшибки","test failure"}, {"Утверждений","assertion"}, {"Исполнения","runtime"},
        {"notAuthorized","notAuthorized"}, {"instance is starting or not authorized","starting or unauthorized"},
        {"Message not found","message not found"}, {"<html","HTML"}, {"<HTML","HTML"},
        {"temporarily unavailable","temporarily unavailable"}, {"timed out","timeout"},
        {"Timeout has been exceeded","timeout"}, {"connection refused","connection refused"},
        {"error_get_vat","error_get_vat"}, {"v2_order_invalid","v2_order_invalid"},
        {"v2_orders_number_is_empty","v2_orders_number_is_empty"}, {"INVALID","INVALID"},
        {"script returned exit code","nonzero exit"}, {"Compilation failed","compile error"},
        {"ERROR in test ","test error"}, {"Missing required MCP decision","missing decision"},
        {"Permission denied","permission denied"}, {"Access is denied","access denied"},
        {"OutOfMemoryError","out of memory"}, {"No space left on device","disk full"},
    }
    function M.summary(nextLine)
        local rows, seen, tags, location, total, failed, result = {}, {}, {}, nil, 0, 0, "unknown"
        local truncated, size = false, 0
        local function emit(value)
            if seen[value] then return end
            if size + #value > 14500 then truncated = true; return end
            rows[#rows+1], seen[value], size = value, true, size + #value + 1
        end
        local function finish(name)
            if location then
                failed = failed + 1
                local row = (name or location) .. (name and " " .. location or "")
                emit(row .. " " .. table.concat(tags, ", "))
            end
            location, tags = nil, {}
        end
        for line in nextLine do
            local library = line:match("ERROR in test ([%w_]+):") or line:match("ERROR: Tests ([%w_]+) failed")
            if library and #library <= 64 then emit("ERROR in test " .. library) end
            local status = line:match("Finished: (%u+)%s*$")
            if status == "SUCCESS" or status == "FAILURE" or status == "ABORTED" or status == "UNSTABLE" then result = status end
            if line:find('"Стек":',1,true) then
                finish()
                local mod, num = line:match("(OPIt_[%w_]+)%.Модуль%((%d+)%)")
                location = mod and (mod .. ":" .. num) or "test"
            end
            if location or line:find("ERROR",1,true) or line:find("Timeout",1,true)
                or line:find("Error",1,true) or line:find("Missing required MCP decision",1,true) then
                for _, pair in ipairs(signs) do
                    if line:find(pair[1],1,true) then
                        if not location then emit(pair[2])
                        elseif not tags[pair[2]] then tags[pair[2]] = true; tags[#tags+1] = pair[2] end
                    end
                end
                local code = line:match("<title>([45]%d%d) ") or line:match("HTTP/%d%.%d ([45]%d%d)")
                if code and location and not tags[code] then tags[code] = true; tags[#tags+1] = "HTTP " .. code end
            end
            local name = line:match('"ПолноеИмяМетода"%s*:%s*"(OPIt_[%w_]+%.[%w_\128-\255]+)"')
            if name then total = total + 1; finish(#name <= 180 and name or nil) end
        end
        finish()
        return ("status=%s methods=%d errorRecords=%d%s\n"):format(result,total,failed,truncated and " truncated" or "")
            .. table.concat(rows,"\n")
    end
    return M
end
