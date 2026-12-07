local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local job, number, lines, outfile = arg[1], arg[2], tonumber(arg[3] or "500"), arg[4]
if not job or not job:match("^[A-Za-z0-9_./]+$") then A.die("Bad job name: " .. tostring(job)) end
if not number or not number:match("^%d+$") then A.die("Bad build number: " .. tostring(number)) end
if not lines or lines < 1 or lines > 5000 then A.die("Bad line count: " .. tostring(arg[3])) end
if not outfile or outfile == "" then A.die("Bad output file") end

local function jenkins_home()
    return A.jenkins_home()
end

local function noise_line(row)
    return row:find("CRLF will be replaced by LF", 1, true) ~= nil
        or row:find("LF will be replaced by CRLF", 1, true) ~= nil
end

local function highlight_line(row)
    return row:find("ERROR in test ", 1, true) ~= nil
        or row:find("Timeout has been exceeded", 1, true) ~= nil
        or row:find("Setting overall build result to ", 1, true) ~= nil
        or row:find("Finished: ", 1, true) ~= nil
        or row:find("ERROR: script returned exit code", 1, true) ~= nil
end

local function remember(into, seen, row)
    if noise_line(row) or not highlight_line(row) or seen[row] then return end
    seen[row] = true
    into[#into + 1] = row
    if #into > 40 then table.remove(into, 1) end
end

local function collect_marks(text)
    local into, seen = {}, {}
    for _, row in ipairs(A.lines(text or "")) do remember(into, seen, row) end
    return into
end

local function excerpt(text, marks)
    local rows = A.lines(text or "")
    local kept = {}
    for i = 1, #rows do
        if not noise_line(rows[i]) then kept[#kept + 1] = rows[i] end
    end
    local cut = kept
    if #kept > lines then
        cut = {}
        for i = #kept - lines + 1, #kept do cut[#cut + 1] = kept[i] end
    end
    local present = {}
    for _, row in ipairs(cut) do present[row] = true end
    local extra = {}
    for _, row in ipairs(marks or {}) do
        if not present[row] then extra[#extra + 1] = row end
    end
    if #extra > 0 then
        cut[#cut + 1] = "---"
        for _, row in ipairs(extra) do cut[#cut + 1] = row end
    end
    return table.concat(cut, "\n")
end

local function scan_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = f:seek("end") or 0
    f:seek("set", 0)
    local marks, seen, carry = {}, {}, ""
    local function on_line(row)
        remember(marks, seen, row)
    end
    while true do
        local chunk = f:read(262144)
        if not chunk or chunk == "" then break end
        carry = carry .. chunk
        local start = 1
        while true do
            local nl = carry:find("\n", start, true)
            if not nl then
                carry = carry:sub(start)
                break
            end
            on_line(carry:sub(start, nl - 1):gsub("\r$", ""))
            start = nl + 1
        end
    end
    if carry ~= "" then on_line(carry) end
    local take = size
    if take > 2097152 then take = 2097152 end
    f:seek("set", size - take)
    local tail = f:read("*a") or ""
    f:close()
    return excerpt(tail, marks)
end

local text = nil
local home = jenkins_home()
if home then
    local parts = {}
    for seg in job:gmatch("[^/]+") do
        parts[#parts + 1] = "jobs"
        parts[#parts + 1] = seg
    end
    parts[#parts + 1] = "builds"
    parts[#parts + 1] = number
    parts[#parts + 1] = "log"
    local logPath = home:gsub("[/\\]+$", "") .. "/" .. table.concat(parts, "/")
    if A.isfile(logPath) then text = scan_file(logPath) end
end

if not text or text == "" then
    local jobPath = {}
    for seg in job:gmatch("[^/]+") do jobPath[#jobPath + 1] = "job/" .. seg end
    local rel = table.concat(jobPath, "/")
    for _, base in ipairs({ "http://127.0.0.1:8080", "http://100.74.74.9:8080" }) do
        local body, code = A.capture({
            "curl", "-fsS", "--max-time", "60", base .. "/" .. rel .. "/" .. number .. "/consoleText",
        })
        if code == 0 and A.trim(body) ~= "" then
            text = excerpt(body, collect_marks(body))
            break
        end
    end
end

if not text or A.trim(text) == "" then A.die("log unavailable for " .. job .. " #" .. number) end
A.write(outfile, (text:gsub("%s+$", "")) .. "\n")
os.exit(0)
