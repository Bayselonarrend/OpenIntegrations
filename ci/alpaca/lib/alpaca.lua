-- Shared helpers for the Alpaca Lua 5.1 scripts.
local function source_dir()
    local src = debug.getinfo(1, "S").source
    if src:sub(1, 1) == "@" then src = src:sub(2) end
    src = src:gsub("\\", "/")
    return src:match("^(.*)/[^/]+$") or "."
end

local libdir = source_dir()
local json = dofile(libdir .. "/json.lua")
local root = libdir:match("^(.*)/[^/]+$") or libdir

local A = {
    json = json,
    lib = libdir,
    root = root,
    out = root .. "/out",
    windows = package.config:sub(1, 1) == "\\",
}

local seq = 0

function A.code(status)
    if status == true or status == 0 then return 0 end
    if status == false or status == nil then return 1 end
    if type(status) == "number" then
        if status < 0 then return 1 end
        if status > 255 then return math.floor(status / 256) % 256 end
        return status
    end
    return 1
end

function A.die(msg)
    io.stderr:write(tostring(msg) .. "\n")
    os.exit(1)
end

function A.quote(s)
    s = tostring(s)
    if A.windows then
        return '"' .. s:gsub('"', '""') .. '"'
    end
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

function A.argv(args)
    local parts = {}
    for i = 1, #args do parts[i] = A.quote(args[i]) end
    return table.concat(parts, " ")
end

function A.exec(line)
    if A.windows then
        local head = "set GH_PROMPT_DISABLED=1& set GH_PAGER=& set GIT_TERMINAL_PROMPT=0& "
        if A.session("PATH") ~= "" then
            head = head .. 'set "PATH=' .. A.session("PATH") .. ';%PATH%"& '
        end
        return A.code(os.execute(head .. line))
    end
    local head = "GH_PROMPT_DISABLED=1 GH_PAGER= GIT_TERMINAL_PROMPT=0 "
    if A.session("PATH") ~= "" then
        head = head .. 'PATH="' .. A.session("PATH") .. ':$PATH" '
    end
    return A.code(os.execute(head .. line))
end

function A.run(args)
    return A.exec(A.argv(args))
end

-- BigFloppa and the publish step move the issue branch on origin while the job
-- runs, so a push from the workspace is rejected as non-fast-forward. The commit
-- touches one agent file, so one rebase onto the fresh remote settles it.
function A.push_branch(branch)
    local pushed = A.run({ "git", "push", "origin", "HEAD:" .. branch })
    if pushed == 0 then return 0 end
    A.clear_shallow_lock()
    if A.run({ "git", "fetch", "origin", branch }) ~= 0 then return pushed end
    if A.run({ "git", "rebase", "FETCH_HEAD" }) ~= 0 then
        A.run({ "git", "rebase", "--abort" })
        return pushed
    end
    return A.run({ "git", "push", "origin", "HEAD:" .. branch })
end

function A.trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function A.ieq(a, b)
    return tostring(a or ""):lower() == tostring(b or ""):lower()
end

-- The agent session is started by T3 Code, not by GitLab CI, so its process knows
-- none of the job variables. They travel in ci/alpaca/out/session.env instead.
-- Every method file loads this library again, so the table is shared by name.
local session = rawget(_G, "ALPACA_SESSION") or {}
rawset(_G, "ALPACA_SESSION", session)

function A.load_session(path)
    local text = A.read(path)
    -- run-t3 writes only non-empty values: keys of a previous job must not survive.
    for key in pairs(session) do session[key] = nil end
    if not text then return false end
    for _, line in ipairs(A.lines(text)) do
        local name, value = line:match("^([%w_]+)=(.*)$")
        if name then session[name] = value end
    end
end

function A.session(name)
    return session[name] or ""
end

function A.env(name)
    return os.getenv(name) or session[name] or ""
end

function A.lines(text)
    local rows = {}
    text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local i = 1
    while i <= #text do
        local j = text:find("\n", i, true)
        if not j then
            rows[#rows + 1] = text:sub(i)
            break
        end
        rows[#rows + 1] = text:sub(i, j - 1)
        i = j + 1
    end
    return rows
end

function A.limit(text, maxLines)
    text = text or ""
    local rows = A.lines(text)
    if #rows <= maxLines then return text end
    local cut = {}
    for i = 1, maxLines do cut[i] = rows[i] end
    return table.concat(cut, "\n") .. "\n..."
end

function A.brief(text)
    local rows = A.lines(text or "")
    if #rows <= 100 then return text end
    local kept = {}
    for i = 1, 40 do kept[#kept + 1] = rows[i] end
    kept[#kept + 1] = ""
    kept[#kept + 1] = "Длинный лог в комментарий не входит. Полный лог смотрят в GitLab CI."
    local mentions = {}
    for i = 41, #rows do
        if rows[i]:find("@", 1, true) then
            mentions[#mentions + 1] = rows[i]
        end
    end
    if #mentions > 0 then
        kept[#kept + 1] = ""
        for i = 1, #mentions do kept[#kept + 1] = mentions[i] end
    end
    print("Shortened a long GitLab comment")
    return table.concat(kept, "\n")
end

function A.tail(text, maxLines)
    text = text or ""
    local rows = A.lines(text)
    if #rows <= maxLines then return text end
    local cut = {}
    local start = #rows - maxLines + 1
    for i = start, #rows do cut[#cut + 1] = rows[i] end
    return "...\n" .. table.concat(cut, "\n")
end

function A.clip(s, maxBytes)
    if #s <= maxBytes then return s end
    local i = maxBytes
    while i > 0 do
        local b = s:byte(i)
        if b < 128 or b >= 192 then break end
        i = i - 1
    end
    if i > 0 then
        local b = s:byte(i)
        local len = b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 1
        if i + len - 1 > maxBytes then i = i - 1 else i = maxBytes end
    end
    return s:sub(1, i)
end

function A.timekey(s)
    return (tostring(s or ""):gsub("(%d%d:%d%d:%d%d)%.%d+", "%1"))
end

-- Hidden GitLab CI origin of a published comment or review.
-- JOB_NAME and BUILD_NUMBER belong to the job that posts the text.
-- The session model comes from t3-model.txt written by run-t3.lua of the same build.
function A.stamp_job(text)
    text = tostring(text or "")
    local job = A.trim(A.env("JOB_NAME")):gsub("%-%-", "-")
    local build = A.trim(A.env("BUILD_NUMBER"))
    if job == "" or not build:match("^%d+$") then return text end
    local agent = ""
    local recorded = A.trim(A.read(A.out .. "/t3-model.txt") or "")
    local recordedBuild, model = recorded:match("^(%d+)%s+(.+)$")
    if recordedBuild == build and model then
        agent = "; agent: " .. model
    end
    local mark = "<!-- alpaca-job: " .. job .. " #" .. build .. agent .. " -->"
    local existing = "<!%-%- alpaca%-job:.-%-%->"
    if text:find(existing) then
        return (text:gsub(existing, mark, 1))
    end
    return mark .. "\n" .. text
end

A.review_handoff="@KseniaTheAlpaca, проверь выполнение исходной задачи и готовность MR к проверке владельцем."

function A.is_review_handoff(stamp,review)
    if not A.ieq(stamp.login,review.author.login) then return false end
    local header=review.body:match("^(<!%-%- alpaca%-job: [^\r\n]+ %-%->)")
    return header and stamp.body:gsub("\r\n","\n")==header.."\n<!-- alpaca -->\n\n"..A.review_handoff
end

function A.isfile(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

function A.isdir(path)
    path = tostring(path or ""):gsub("[/\\]+$", "")
    if path == "" then return false end
    local line
    if A.windows then
        line = "pushd " .. A.quote(path) .. " >nul 2>&1 && popd && echo DIR"
    else
        line = "test -d " .. A.quote(path) .. " && echo DIR"
    end
    local p = io.popen(line, "r")
    if not p then return false end
    local text = p:read("*a") or ""
    p:close()
    return text:find("DIR", 1, true) ~= nil
end

function A.mkdirs(path)
    if path == nil or path == "" or A.isdir(path) then return end
    if A.windows then
        A.exec("mkdir " .. A.quote(path))
    else
        A.exec("mkdir -p " .. A.quote(path))
    end
end

function A.rmtree(path)
    if A.isdir(path) then
        if A.windows then
            A.exec("rmdir /s /q " .. A.quote(path))
        else
            A.exec("rm -rf " .. A.quote(path))
        end
    elseif A.isfile(path) then
        os.remove(path)
    end
end

function A.read(path, keepBom)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a") or ""
    f:close()
    if not keepBom and text:sub(1, 3) == "\239\187\191" then text = text:sub(4) end
    return text
end

function A.write(path, text)
    local dir = path:match("^(.*)[/\\][^/\\]+$")
    if dir then A.mkdirs(dir) end
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

function A.atomic(path, text)
    local part = path .. ".part"
    A.write(part, text)
    if A.windows then
        local function win(s) return A.quote((s:gsub("/", "\\"))) end
        assert(A.exec("move /y " .. win(part) .. " " .. win(path) .. " >nul") == 0, "Cannot replace " .. path)
    else
        assert(os.rename(part, path))
    end
end

function A.secret_needles()
    local list, seen = {}, {}
    local function add(value)
        value = tostring(value or "")
        if #value < 8 or seen[value] then return end
        seen[value] = true
        list[#list + 1] = value
    end
    -- The MCP header is saved in the T3 Code settings of this user.
    local t3home = A.env("T3CODE_HOME")
    if t3home == "" then
        t3home = (A.windows and A.env("USERPROFILE") or A.env("HOME")) .. "/.t3"
    end
    for _, path in ipairs({ t3home .. "/userdata/settings.json" }) do
        local text = A.read(path)
        if text then
            for basic in text:gmatch("Basic ([A-Za-z0-9+/=]+)") do add(basic) end
        end
    end
    table.sort(list, function(a, b) return #a > #b end)
    return list
end

function A.redact(text)
    if type(text) ~= "string" or text == "" then return text or "", 0 end
    local needles = A.secret_needles()
    if #needles == 0 then return text, 0 end
    local count = 0
    for _, needle in ipairs(needles) do
        local from, out, found = 1, {}, false
        while true do
            local at = text:find(needle, from, true)
            if not at then
                out[#out + 1] = text:sub(from)
                break
            end
            found = true
            count = count + 1
            out[#out + 1] = text:sub(from, at - 1)
            out[#out + 1] = "[mcp]"
            from = at + #needle
        end
        if found then text = table.concat(out) end
    end
    return text, count
end

function A.redact_file(path)
    local text = A.read(path)
    if not text or text:find("\0", 1, true) then return 0 end
    local nextText, count = A.redact(text)
    if count > 0 then
        A.write(path, nextText)
        print("Removed MCP token from " .. tostring(path):gsub("\\", "/"))
    end
    return count
end

function A.redact_changes()
    local text, code = A.capture({ "git", "status", "--porcelain", "-z" })
    if code ~= 0 or not text or text == "" then return 0 end
    local count, i = 0, 1
    while i <= #text do
        local bound = text:find("\0", i, true)
        if not bound then break end
        local rec = text:sub(i, bound - 1)
        i = bound + 1
        if #rec >= 4 then
            local path = rec:sub(4)
            local kind = rec:sub(1, 1)
            if kind == "R" or kind == "C" then
                local nextBound = text:find("\0", i, true)
                if nextBound then
                    path = text:sub(i, nextBound - 1)
                    i = nextBound + 1
                end
            end
            path = path:gsub("\\", "/")
            if path ~= "" and A.isfile(path) then count = count + A.redact_file(path) end
        end
    end
    return count
end

function A.filesize(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local n = f:seek("end")
    f:close()
    return n
end

function A.temp(tag)
    seq = seq + 1
    A.mkdirs(A.out)
    return A.out .. "/_tmp_" .. tag .. "_" .. seq .. ".txt"
end

function A.capture(args,keepBom)
    local path = A.temp("cap")
    local code = A.exec(A.argv(args) .. " > " .. A.quote(path))
    local text = A.read(path,keepBom) or ""
    os.remove(path)
    return text, code
end

function A.listdirs(path)
    if not A.isdir(path) then return {} end
    local line
    if A.windows then
        line = "cmd /d /c dir /b /ad " .. A.quote(path)
    else
        line = "find " .. A.quote(path) .. " -mindepth 1 -maxdepth 1 -type d"
    end
    local p = io.popen(line, "r")
    if not p then return {} end
    local text = p:read("*a") or ""
    p:close()
    local names = {}
    for _, row in ipairs(A.lines(text)) do
        local name = row:gsub("\\", "/"):match("([^/]+)$")
        if name and name ~= "" and name ~= "." and name ~= ".." then
            names[#names + 1] = name
        end
    end
    return names
end

function A.norm(path)
    path = tostring(path or ""):gsub("\\", "/")
    local drive = path:match("^(%a:)")
    local absolute = path:sub(1, 1) == "/"
    local parts, n = {}, 0
    for seg in path:gmatch("[^/]+") do
        if seg == ".." then
            if n > 0 and parts[n] ~= ".." and not parts[n]:match("^%a:$") then
                parts[n] = nil
                n = n - 1
            elseif not drive and not absolute then
                n = n + 1
                parts[n] = seg
            end
        elseif seg ~= "." then
            n = n + 1
            parts[n] = seg
        end
    end
    local out = table.concat(parts, "/", 1, n)
    if absolute then return "/" .. out end
    return out
end

function A.git_dir(start)
    local dir = tostring(start or A.cwd()):gsub("\\", "/"):gsub("/+$", "")
    while dir ~= "" do
        local dot = dir .. "/.git"
        if A.isfile(dot) then
            local text = A.read(dot) or ""
            local pointed = text:match("gitdir:%s*([^\r\n]+)")
            if pointed and pointed ~= "" then
                pointed = pointed:gsub("\\", "/"):gsub("%s+$", "")
                if not pointed:match("^%a:/") and pointed:sub(1, 1) ~= "/" then
                    if dir:sub(-1) == "/" then
                        pointed = dir .. pointed
                    else
                        pointed = dir .. "/" .. pointed
                    end
                end
                return pointed:gsub("/+$", "")
            end
        elseif A.isdir(dot) then
            return dot
        end
        local parent = dir:match("^(.*)/[^/]+$")
        if not parent or parent == dir then break end
        dir = parent
    end
    return nil
end

-- The main overlay leaves files the issue branch does not track untracked after
-- the index reset. Hide them and the MCP runtime log from git status through
-- .git/info/exclude: they are pipeline artifacts, not agent edits, and the
-- release/dirty guards must not see them on branches older than the overlay.
-- The MCP runtime log goes too, with its dated rotations: the jar writes them
-- into the workspace root when a session starts, and a file that appears there
-- makes run-t3.lua count a session that failed on its first turn as one that
-- edited something, so the next model is never tried.
function A.hide_overlay()
    local gitdir = A.git_dir()
    if not gitdir then return end
    local paths = { "ci/alpaca" }
    local treeArgs = { "git", "ls-tree", "-r", "--name-only", "origin/main", "--" }
    local listArgs = { "git", "ls-files", "--" }
    for _, path in ipairs(A.tooling()) do paths[#paths + 1] = path end
    for _, path in ipairs(paths) do
        treeArgs[#treeArgs + 1] = path
        listArgs[#listArgs + 1] = path
    end
    local mainText, mainCode = A.capture(treeArgs)
    if mainCode ~= 0 then return end
    local listText, listCode = A.capture(listArgs)
    if listCode ~= 0 then return end
    local tracked = {}
    for _, line in ipairs(A.lines(listText)) do
        local path = A.trim(line)
        if path ~= "" then tracked[path] = true end
    end
    local patterns = { "/mcp-server.log", "/mcp-server.log.*" }
    for _, line in ipairs(A.lines(mainText)) do
        local path = A.trim(line)
        if path ~= "" and not tracked[path] then
            patterns[#patterns + 1] = "/" .. path
        end
    end
    local file = gitdir .. "/info/exclude"
    local kept = {}
    local inside = false
    for _, line in ipairs(A.lines(A.read(file) or "")) do
        if line == "# alpaca overlay (managed)" then
            inside = true
        elseif line == "# end alpaca overlay" then
            inside = false
        elseif not inside then
            kept[#kept + 1] = line
        end
    end
    kept[#kept + 1] = "# alpaca overlay (managed)"
    for _, pattern in ipairs(patterns) do kept[#kept + 1] = pattern end
    kept[#kept + 1] = "# end alpaca overlay"
    A.write(file, table.concat(kept, "\n") .. "\n")
end

-- Files outside ci/alpaca that the job runs from main while the workspace is on
-- the issue branch: the add-in tooling and the conversion script of the MCP
-- convert_ru_os. The branch keeps its copy from the day it was cut, and a fix on
-- main must reach the job without a merge (AlpacaWork #131: the entry point of
-- ConvertRu.os was fixed on main, the branch still had the broken one).
function A.tooling()
    return {
        "src/addins/sync-addins.bat",
        "src/addins/sync-addins.sh",
        "src/addins/publish-addins.lua",
        "ci/os/ConvertRu.os",
    }
end

-- Puts main's copies of A.tooling() into the working tree and hides them from git
-- with the skip-worktree bit. A file the branch does not track stays untracked and
-- is excluded by A.hide_overlay. Returns the git exit code, 0 when all is done.
function A.overlay_tooling()
    local paths = A.tooling()
    for _, path in ipairs(paths) do
        local marked, code = A.capture({ "git", "ls-files", "-v", "--", path })
        if code ~= 0 then return code end
        for _, line in ipairs(A.lines(marked)) do
            if line:sub(1, 2) == "S " then
                code = A.run({ "git", "update-index", "--no-skip-worktree", "--", line:sub(3) })
                if code ~= 0 then return code end
            end
        end
    end
    local checkoutArgs = { "git", "checkout", "-f", "origin/main", "--" }
    local resetArgs = { "git", "reset", "-q", "HEAD", "--" }
    local listArgs = { "git", "ls-files", "--" }
    for _, path in ipairs(paths) do
        checkoutArgs[#checkoutArgs + 1] = path
        resetArgs[#resetArgs + 1] = path
        listArgs[#listArgs + 1] = path
    end
    local code = A.run(checkoutArgs)
    if code ~= 0 then return code end
    code = A.run(resetArgs)
    if code ~= 0 then return code end
    local tracked, trackedCode = A.capture(listArgs)
    if trackedCode ~= 0 then return trackedCode end
    for _, file in ipairs(A.lines(tracked)) do
        if file ~= "" then
            code = A.run({ "git", "update-index", "--skip-worktree", "--", file })
            if code ~= 0 then return code end
        end
    end
    return 0
end

-- A killed fetch --depth or --deepen leaves this file, and the next fetch stops.
-- A lock held by a live git process stays: the delete fails and the caller retries later.
function A.clear_shallow_lock(start)
    local gitdir = A.git_dir(start)
    if not gitdir then return false end
    local lock = gitdir .. "/shallow.lock"
    if not A.isfile(lock) then return false end
    return os.remove(lock) and true or false
end

function A.cwd()
    local path = A.temp("cwd")
    -- On Windows `cd` is a builtin of the cmd that runs the script.
    local code = A.exec((A.windows and "cd" or "pwd") .. " > " .. A.quote(path))
    if code ~= 0 then A.die("cwd failed with " .. tostring(code)) end
    local text = A.trim(A.read(path) or "")
    os.remove(path)
    return text
end

function A.abspath(path)
    path = tostring(path or ""):gsub("\\", "/")
    local rooted = path:match("^%a:/") or path:match("^/")
    if not rooted then
        local cwd = A.cwd():gsub("\\", "/")
        if cwd:sub(-1) ~= "/" then cwd = cwd .. "/" end
        path = cwd .. path
    end
    return A.norm(path)
end

function A.sleep(seconds)
    seconds = tonumber(seconds) or 1
    if seconds < 1 then seconds = 1 end
    if A.windows then
        os.execute("ping -n " .. math.floor(seconds + 1) .. " 127.0.0.1 > nul")
    else
        os.execute("sleep " .. math.floor(seconds))
    end
end

local function proc_pid(proc)
    if type(proc) == "table" then return proc.pid end
    return proc
end

function A.alive(proc)
    local pid = tostring(proc_pid(proc) or "")
    if pid == "" then return false end
    if A.windows then
        local text = A.capture({ "tasklist", "/FI", "PID eq " .. pid, "/NH" })
        return text:find("%f[%d]" .. pid .. "%f[%D]") ~= nil
    end
    return A.run({ "kill", "-0", pid }) == 0
end

local function unix_rows()
    local path = A.temp("ps")
    local code = A.exec("ps -A -o pid= -o ppid= > " .. A.quote(path))
    local text = A.read(path) or ""
    os.remove(path)
    if code ~= 0 then return {} end
    local rows = {}
    for _, line in ipairs(A.lines(text)) do
        local pid, ppid = line:match("^%s*(%d+)%s+(%d+)%s*$")
        if pid then rows[#rows + 1] = { pid = pid, ppid = ppid } end
    end
    return rows
end

local function unix_descendants(pid, rows, out)
    for _, row in ipairs(rows) do
        if row.ppid == tostring(pid) then
            unix_descendants(row.pid, rows, out)
            out[#out + 1] = row.pid
        end
    end
end

function A.kill(proc)
    local pid = tostring(proc_pid(proc) or "")
    if pid == "" then return end
    if A.windows then
        A.run({ "taskkill", "/F", "/T", "/PID", pid })
        return
    end
    local victims = {}
    unix_descendants(pid, unix_rows(), victims)
    victims[#victims + 1] = pid
    for _, item in ipairs(victims) do
        A.exec("kill -TERM " .. item .. " >/dev/null 2>&1")
    end
    for _, item in ipairs(victims) do
        A.exec("kill -KILL " .. item .. " >/dev/null 2>&1")
    end
end

function A.which(name)
    local text, code
    if A.windows then
        text, code = A.capture({ "where.exe", name })
    else
        local path = A.temp("which")
        code = A.exec("command -v " .. A.quote(name) .. " > " .. A.quote(path) .. " 2>/dev/null")
        text = A.read(path) or ""
        os.remove(path)
    end
    if code ~= 0 then return nil end
    for _, line in ipairs(A.lines(text)) do
        local found = A.trim(line)
        if found ~= "" and not found:lower():match("%.ps1$") and A.isfile(found) then
            return found
        end
    end
    return nil
end

local function cmd_quote(s)
    return '"' .. tostring(s):gsub("%%", "%%%%"):gsub('"', '""') .. '"'
end

local function spawn_windows(opts)
    local tag = opts.tag
    local runner = A.out .. "/run-agent.cmd"
    if tag and tag ~= "" then runner = A.out .. "/run-" .. tag .. ".cmd" end
    local bits = { "call" }
    -- A quoted bare name reaches a .bat shim with %0 unexpanded, so %~dp0 points
    -- at the cwd instead of the shim directory (opm.bat loses its lib). The full
    -- path keeps %~dp0 correct. cmd.exe also rejects quoted switches: /d and /c
    -- stay unquoted or the spawned command dies before it runs.
    local argv = opts.argv or {}
    local program = argv[1]
    local is_cmd = type(program) == "string"
        and (program:lower() == "cmd" or program:lower() == "cmd.exe"
            or program:lower():match("[/\\]cmd%.exe$") ~= nil)
    if type(program) == "string" and not program:match("^%a:[/\\]") and program:sub(1, 1) ~= "/" then
        local found = A.which(program)
        if found then program = found end
    end
    for index, arg in ipairs(argv) do
        if index == 1 then
            bits[#bits + 1] = cmd_quote(program)
        elseif is_cmd and tostring(arg):match("^/%a") then
            bits[#bits + 1] = tostring(arg)
        else
            bits[#bits + 1] = cmd_quote(arg)
        end
    end
    local lines = { "@echo off" }
    if opts.path_prefix and opts.path_prefix ~= "" then
        lines[#lines + 1] = 'set "PATH=' .. opts.path_prefix .. ';%PATH%"'
    end
    for _, pair in ipairs(opts.env or {}) do
        lines[#lines + 1] = 'set "' .. pair[1] .. '=' .. pair[2] .. '"'
    end
    if opts.cwd and opts.cwd ~= "" then
        lines[#lines + 1] = "cd /d " .. cmd_quote(opts.cwd) .. " || exit /b 1"
    end
    lines[#lines + 1] = table.concat(bits, " ") .. " < NUL > " .. cmd_quote(opts.log) .. " 2>&1"
    lines[#lines + 1] = "set ALPACA_CODE=%ERRORLEVEL%"
    lines[#lines + 1] = "> " .. cmd_quote(opts.exitfile) .. " echo %ALPACA_CODE%"
    lines[#lines + 1] = "exit /b %ALPACA_CODE%"
    A.write(runner, table.concat(lines, "\r\n") .. "\r\n")
    local vbs = A.out .. "/spawn.vbs"
    if tag and tag ~= "" then vbs = A.out .. "/spawn-" .. tag .. ".vbs" end
    local pidfile = A.abspath(opts.exitfile) .. ".pid"
    os.remove(pidfile)
    A.write(vbs, table.concat({
        'Set sh = CreateObject("WScript.Shell")',
        'Set fso = CreateObject("Scripting.FileSystemObject")',
        'Set ex = sh.Exec("cmd.exe /d /c """ & WScript.Arguments(0) & """")',
        'Set pid = fso.CreateTextFile(WScript.Arguments(1), True)',
        "pid.WriteLine ex.ProcessID",
        "pid.Close",
        "Do While ex.Status = 0",
        "  WScript.Sleep 400",
        "Loop",
        "",
    }, "\r\n"))
    local pipe = io.popen(
        "cscript //nologo " .. A.quote(A.abspath(vbs)) .. " " .. A.quote(A.abspath(runner)) .. " " .. A.quote(pidfile),
        "r"
    )
    if not pipe then return nil end
    local pid = nil
    for _ = 1, 10 do
        pid = tonumber(A.trim(A.read(pidfile) or ""))
        if pid then break end
        A.sleep(1)
    end
    if not pid then
        pipe:close()
        return nil
    end
    return { pid = pid, pipe = pipe, exitfile = opts.exitfile }
end

local function spawn_unix(opts)
    local tag = opts.tag
    local script = A.out .. "/run-agent.sh"
    if tag and tag ~= "" then script = A.out .. "/run-" .. tag .. ".sh" end
    local pidfile = opts.exitfile .. ".pid"
    os.remove(pidfile)
    local lines = { "#!/bin/sh", "printf '%s\\n' \"$$\" > " .. A.quote(pidfile) }
    if opts.path_prefix and opts.path_prefix ~= "" then
        local path = opts.path_prefix .. ":" .. A.env("PATH")
        lines[#lines + 1] = "export PATH=" .. A.quote(path)
    end
    for _, pair in ipairs(opts.env or {}) do
        lines[#lines + 1] = "export " .. pair[1] .. "=" .. A.quote(pair[2])
    end
    if opts.cwd and opts.cwd ~= "" then
        lines[#lines + 1] = "cd " .. A.quote(opts.cwd) .. " || exit 1"
    end
    lines[#lines + 1] = A.argv(opts.argv) .. " < /dev/null > " .. A.quote(opts.log) .. " 2>&1"
    lines[#lines + 1] = "status=$?"
    lines[#lines + 1] = "printf '%s\\n' \"$status\" > " .. A.quote(opts.exitfile)
    lines[#lines + 1] = "exit \"$status\""
    A.write(script, table.concat(lines, "\n") .. "\n")
    local launch = "nohup sh " .. A.quote(script) .. " >/dev/null 2>&1 &"
    if A.exec("command -v setsid >/dev/null 2>&1") == 0 then
        launch = "setsid sh " .. A.quote(script) .. " >/dev/null 2>&1 &"
    end
    if A.exec(launch) ~= 0 then return nil end
    local pid = nil
    for _ = 1, 10 do
        pid = tonumber(A.trim(A.read(pidfile) or ""))
        if pid then break end
        A.sleep(1)
    end
    if not pid then return nil end
    return { pid = pid, exitfile = opts.exitfile }
end

function A.spawn(opts)
    A.mkdirs(A.out)
    os.remove(opts.log)
    os.remove(opts.exitfile)
    if A.windows then return spawn_windows(opts) end
    return spawn_unix(opts)
end

function A.finish(proc)
    if proc.pipe then
        proc.pipe:read("*a")
        proc.pipe:close()
        proc.pipe = nil
    end
    return tonumber(A.trim(A.read(proc.exitfile) or ""))
end

function A.decode(text, what)
    local ok, value = pcall(json.decode, text)
    if not ok then A.die((what or "command") .. " returned invalid JSON") end
    return value
end

function A.json_out(args, what)
    local text, code = A.capture(args)
    if code ~= 0 then A.die((what or "command") .. " failed with " .. tostring(code)) end
    text = A.trim(text)
    if text == "" then return nil end
    return A.decode(text, what)
end

function A.issue()
    local issue = A.env("ALPACA_ISSUE")
    if not issue:match("^%d+$") then A.die("Bad ALPACA_ISSUE: " .. issue) end
    return issue
end

function A.branch()
    local issue = A.issue()
    local branch = A.env("ALPACA_BRANCH")
    if branch ~= "alpaca/" .. issue then A.die("Branch does not match issue: " .. branch) end
    return branch
end

local profiles
function A.agents()
    if profiles then return profiles end
    local list = {}
    for _, name in ipairs(A.listdirs(A.root .. "/agents")) do
        local path = A.root .. "/agents/" .. name .. "/agent.json"
        if A.isfile(path) then
            local agent = A.decode(A.read(path), path)
            agent.id = agent.id or name
            list[#list + 1] = agent
        end
    end
    table.sort(list, function(a, b)
        local ra = A.ieq(a.role, "author") and 0 or 1
        local rb = A.ieq(b.role, "author") and 0 or 1
        if ra ~= rb then return ra < rb end
        return tostring(a.id) < tostring(b.id)
    end)
    profiles = list
    return list
end

function A.agent(id)
    if not id or id == "" then A.die("ALPACA_AGENT is empty") end
    for _, agent in ipairs(A.agents()) do
        if A.ieq(agent.id, id) then return agent end
    end
    A.die("Unknown agent: " .. id)
end

function A.reacts(agent, login)
    if type(agent.reactTo) ~= "table" then return false end
    for _, who in ipairs(agent.reactTo) do
        if A.ieq(who, login) then return true end
    end
    return false
end

function A.mentioned(agent, body)
    if type(body) ~= "string" or body == "" then return false end
    return body:lower():find("@" .. tostring(agent.login):lower(), 1, true) ~= nil
end

function A.eyes(stamp, login)
    for _, who in ipairs(stamp.eyes or {}) do
        if A.ieq(who, login) then return true end
    end
    return false
end

function A.latest_start(agent, stamps)
    local best = nil
    for _, stamp in ipairs(stamps) do
        if stamp.kind == "start" and A.ieq(stamp.login, agent.login) then
            if not best or A.timekey(stamp.at) > A.timekey(best) then best = stamp.at end
        end
    end
    return best
end

function A.mentions_agent(body)
    if type(body) ~= "string" or body == "" then return false end
    local low = body:lower()
    for _, agent in ipairs(A.agents()) do
        if low:find("@" .. tostring(agent.login):lower(), 1, true) then return true end
    end
    return false
end

function A.trusted(login)
    if A.ieq(login, "bayselonarrend") then return true end
    for _, peer in ipairs(A.agents()) do
        if A.ieq(peer.login, login) then return true end
    end
    return false
end

-- Count distinct job runs across all roles since the last owner directive.
function A.hops(stamps)
    local start, seen, n = "", {}, 0
    for _, stamp in ipairs(stamps) do
        if stamp.at > start and A.ieq(stamp.login, "bayselonarrend") and A.mentions_agent(stamp.body) then
            start = stamp.at
        end
    end
    for _, stamp in ipairs(stamps) do
        local id = stamp.body:match("<!%-%- alpaca%-job: ([^;>]+ #%d+)")
        if id and stamp.at > start and not seen[id] and A.trusted(stamp.login)
            and not A.ieq(stamp.login, "bayselonarrend") then
            seen[id], n = true, n + 1
        end
    end
    return n
end

function A.latest_directive(stamps, agent)
    if stamps.waiting then
        if stamps.ready and (not agent or A.mentioned(agent,stamps.ready.body)) then return stamps.ready end
        return nil
    end
    local best = nil
    for _, stamp in ipairs(stamps) do
        if stamp.resumeBoundary then
            best=nil
            local ready=stamp.resumeBoundary
            if type(ready)=="table" and (not agent or A.mentioned(agent,ready.body)) then best=ready end
        end
        if stamp.kind ~= "start" and A.mentions_agent(stamp.body) then
            if (not agent or A.reacts(agent, stamp.login)) and not (agent and A.ieq(stamp.login, agent.login)) then
                if not best or A.timekey(stamp.at) > A.timekey(best.at) then best = stamp end
            end
        end
    end
    return best
end

function A.wakes(agent, stamp, latest, directive)
    if stamp.kind == "start" then return false end
    if A.ieq(stamp.login, agent.login) then return false end
    if not A.reacts(agent, stamp.login) then return false end
    if A.eyes(stamp, agent.login) then return false end
    if latest and A.timekey(stamp.at) <= A.timekey(latest) then return false end
    if not directive then return false end
    if directive.id ~= "" then
        if stamp.id ~= directive.id then return false end
    elseif A.timekey(stamp.at) ~= A.timekey(directive.at) or not A.ieq(stamp.login, directive.login) then
        return false
    end
    return A.mentioned(agent, stamp.body)
end

function A.is_feelings(path)
    path = tostring(path or ""):gsub("\\", "/")
    return path:match("^ci/alpaca/agents/[^/]+/feelings%.txt$") ~= nil
end

function A.is_notes(path)
    path = tostring(path or ""):gsub("\\", "/")
    return path:match("^%.agents/notes/") ~= nil
end

function A.nikita_path(path)
    path = tostring(path or ""):gsub("\\", "/")
    if path:match("^ci/alpaca/out/") or path:match("^%.agents/mcp/cache/") then return false end
    if path == "AGENTS.md" or path == ".gitlab-ci.yml" then return true end
    if path:match("^%.agents/") or path:match("^ci/") or path:match("^service/") then return true end
    return false
end

function A.feelings_snapshot()
    local bag = {}
    local root = "ci/alpaca/agents"
    if not A.isdir(root) then return bag end
    for _, name in ipairs(A.listdirs(root)) do
        local path = root .. "/" .. name .. "/feelings.txt"
        local text = A.read(path)
        if text then bag[path] = text end
    end
    return bag
end

function A.feelings_restore(bag)
    if type(bag) ~= "table" then return end
    for path, text in pairs(bag) do
        A.write(path, text)
    end
end

function A.listfiles(path)
    if not A.isdir(path) then return {} end
    local line
    if A.windows then
        line = "cmd /d /c dir /s /b /a-d " .. A.quote(path)
    else
        line = "find " .. A.quote(path) .. " -type f"
    end
    local p = io.popen(line, "r")
    if not p then return {} end
    local text = p:read("*a") or ""
    p:close()
    local names = {}
    for _, row in ipairs(A.lines(text)) do
        row = A.trim(row)
        if row ~= "" then names[#names + 1] = row:gsub("\\", "/") end
    end
    return names
end

function A.notes_snapshot()
    local bag = {}
    for _, file in ipairs(A.listfiles(".agents/notes")) do
        local at = file:find("/.agents/notes/", 1, true)
        local rel
        if at then
            rel = file:sub(at + #".agents/notes/")
        elseif file:sub(1, #".agents/notes/") == ".agents/notes/" then
            rel = file:sub(#".agents/notes/" + 1)
        end
        if rel and rel ~= "" and not rel:find("..", 1, true) then
            local text = A.read(file)
            if text then bag[rel] = text end
        end
    end
    return bag
end

function A.notes_restore(bag)
    if type(bag) ~= "table" then return end
    for rel, text in pairs(bag) do
        rel = tostring(rel):gsub("\\", "/"):gsub("^/+", "")
        if rel ~= "" and not rel:find("..", 1, true) and not rel:find(":", 1, true) then
            A.write(".agents/notes/" .. rel, text)
        end
    end
end

function A.with_identity(agent, fn)
    local path = A.abspath(A.out .. "/identity.config")
    local function git_quote(s)
        return '"' .. tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
    end
    A.write(path, "[user]\n\tname = " .. git_quote(agent.name) .. "\n\temail = " .. git_quote(agent.email) .. "\n")
    local prev = A.trim((A.capture({ "git", "config", "--local", "--get", "include.path" })))
    local code = A.run({ "git", "config", "--local", "include.path", path })
    if code ~= 0 then return code end
    local ok, result = pcall(fn)
    if prev ~= "" then
        A.run({ "git", "config", "--local", "include.path", prev })
    else
        A.run({ "git", "config", "--local", "--unset", "include.path" })
    end
    if not ok then error(result, 0) end
    return result
end

return A
