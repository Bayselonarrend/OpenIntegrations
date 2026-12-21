return function(A)
    local C = { full = "OPITest/OpiFullTest/OpiOsWinRu" }

    -- Stock Windows Lua 5.1 uses the ANSI code page for io.open. Let
    -- PowerShell read Unicode paths without putting the path in a command.
    function C.source(path)
        local text = A.read(path)
        if text or not A.windows or not path:find("[\128-\255]") then return text end
        local input = A.temp("source")
        A.write(input, A.abspath(path))
        local quoted = A.abspath(input):gsub("'", "''")
        local command = "$p=[IO.File]::ReadAllText('" .. quoted .. "');" ..
            "if(!(Test-Path -LiteralPath $p -PathType Leaf)){exit 1};" ..
            "[Console]::OutputEncoding=[Text.Encoding]::UTF8;[Console]::Write([IO.File]::ReadAllText($p))"
        local data, status = A.capture({ "powershell", "-NoProfile", "-NonInteractive", "-Command", command })
        os.remove(input)
        if status == 0 then return data end
    end

    function C.valid_job(value)
        return value == "none" or value == C.full
            or type(value) == "string" and value:match("^OPITest/OpiSplitTests/[%w]+/OpiOsWinRu$") ~= nil
    end

    function C.substantive(paths)
        for path in paths:gmatch("[^%z]+") do
            if not A.is_notes(path) and not A.is_feelings(path) then return true end
        end
        return false
    end

    function C.generated(p)
        return p:match("^src/en/") or p:match("^src/ru/OInt/") or p:find("/OPItc_", 1, true)
            or p:find("/OPI_BuildHash/", 1, true) or p == "service/last_build_hash.txt"
            or p == "ci/installer_set/share/oint/.versionhash"
            or (p:match("^src/ru/cli/data/Classes/index/") and not p:match("/lib%.json$"))
            or (p:match("^docs/") and (p:match("%.mdx$") or p:find("/results/", 1, true)
                or p:find("/examples/", 1, true) or p:match("/methods%.json$")))
    end

    function C.parse(data)
        local rows = {}
        for line in data:gmatch("[^%z]+") do
            local plus, minus, path = line:match("^([%d%-]+)\t([%d%-]+)\t(.+)$")
            assert(path, "Invalid git numstat record")
            rows[#rows + 1] = { path = path, plus = plus, minus = minus }
        end
        return rows
    end

    function C.read(base, head)
        base, head = base or "origin/main", head or "HEAD"
        local rev, code = A.capture({ "git", "merge-base", base, head })
        if code ~= 0 then return nil, "merge-base unavailable" end
        rev = A.trim(rev)
        local data
        data, code = A.capture({ "git", "diff", "--numstat", "-z", "--no-renames", rev, head, "--" })
        if code ~= 0 then return nil, "git diff failed" end
        return C.parse(data), rev
    end

    -- Map changed line intervals to the declarations in the current BSL.
    -- Deleted methods and changes outside methods remain visible in git_diff.
    function C.methods(rows, base)
        local found, scanned = {}, 0
        if not base or not base:match("^%x+$") then return found end
        for _, row in ipairs(rows or {}) do
            local module = row.path:match("^src/ru/BSL/[%w]+/src/CommonModules/(OPIt?_[%w_]+)/Module%.bsl$")
            if module and not C.generated(row.path) and scanned < 20 then
                scanned = scanned + 1
                local diff, code = A.capture({ "git", "diff", "--unified=0", base, "HEAD", "--", row.path })
                local ranges = {}
                if code == 0 then
                    for first, count in diff:gmatch("\n@@ %-%d+,?%d* %+(%d+),?(%d*) @@") do
                        ranges[#ranges + 1] = { tonumber(first), tonumber(first) + (tonumber(count) or 1) - 1 }
                    end
                end
                local i, active = 1, nil
                for lineNo, line in ipairs(A.lines(A.read(row.path) or "")) do
                    if not ranges[i] then break end
                    local name = line:match("^%s*Функция%s+([^%s%(]+)") or line:match("^%s*Процедура%s+([^%s%(]+)")
                    if name then active = module .. "." .. name end
                    while ranges[i] and lineNo > ranges[i][2] do i = i + 1 end
                    if active and ranges[i] and lineNo >= ranges[i][1] then
                        found[#found + 1] = active
                        active = nil
                    end
                    if line:match("^%s*КонецФункции") or line:match("^%s*КонецПроцедуры") then active = nil end
                end
            end
        end
        return found
    end

    function C.summary(rows)
        local lines, hidden = {}, 0
        for _, row in ipairs(rows) do
            if C.generated(row.path) then
                hidden = hidden + 1
            else
                local rank = row.path:match("^src/") and "1" or row.path:match("^docs/") and "3" or "2"
                lines[#lines + 1] = rank .. "+" .. row.plus .. " -" .. row.minus .. " " .. row.path
            end
        end
        table.sort(lines)
        for i, line in ipairs(lines) do lines[i] = line:sub(2) end
        return "Generated files omitted: " .. hidden .. "\n" .. A.clip(table.concat(lines, "\n"), 6000)
    end

    -- Only use split when the canonical registry and both modules agree.
    function C.pick(rows, requested, registry)
        if not rows then return C.full end
        local lib, ambiguous
        for _, row in ipairs(rows) do
            local p = row.path
            if not C.generated(p) then
                local name = p:match("^src/ru/BSL/[^/]+/src/CommonModules/OPIt?_([%w]+)/")
                if name then
                    if lib and name ~= lib then return C.full end
                    lib = name
                elseif p:match("^src/ru/BSL/") or p:match("^src/addins/") or p == "data.sqlite.gpg"
                    or p == "service/dictionaries/en.json" or p:match("/lib%.json$") then
                    ambiguous = true
                end
            end
        end
        if ambiguous then return nil end
        if not lib then return requested and C.full or "none" end
        if not registry then
            local path = "src/ru/BSL/Tests/src/CommonModules/"
            if not A.isfile(path .. "OPIt_" .. lib .. "/Module.bsl") then return nil end
            registry = C.source(path .. "OPI_ПолучениеДанныхТестов/Module.bsl") or ""
        end
        local section = registry:match("Функция ПолучитьТаблицуТестов.-МассивТестов%s*=") or ""
        if not section:find('"' .. lib .. '"', 1, true) then return nil end
        return "OPITest/OpiSplitTests/" .. lib .. "/OpiOsWinRu"
    end

    function C.log(text)
        local errors, results, last = {}, {}, {}
        for _, row in ipairs(A.lines(text)) do
            local short = A.clip(row, 480)
            if row:match("^OPITest/") or row:find("did not start", 1, true) then
                results[#results + 1] = short
            elseif row:find("ERROR in test ", 1, true) or row:find("Timeout", 1, true)
                or row:find("Exception", 1, true) or row:find("Ошибка", 1, true) then
                if #errors < 24 then errors[#errors + 1] = short end
            end
            last[#last + 1] = short
        end
        local details = #errors > 0 and table.concat(errors, "\n") or A.tail(table.concat(last, "\n"), 12)
        if #results == #last then details = "" end
        return A.clip(table.concat(results, "\n"), 4000) .. "\n" .. A.clip(details, 4500)
    end
    return C
end
