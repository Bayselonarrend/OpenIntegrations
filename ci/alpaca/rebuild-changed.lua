local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local countText, countCode = A.capture({ "git", "rev-list", "--count", "origin/main..HEAD" })
if countCode ~= 0 then os.exit(countCode) end
local ahead = tonumber(A.trim(countText)) or 0
if ahead == 0 and arg[1] == "--check" then os.exit(3) end
if ahead == 0 then A.die("Branch is not ahead of main") end

local text, code = A.capture({
    "git", "diff", "--name-only", "origin/main", "HEAD", "--", "src/addins",
})
if code ~= 0 then os.exit(code) end

local seen = {}
local names = {}
for _, row in ipairs(A.lines(text)) do
    local name = row:gsub("\\", "/"):match("^src/addins/([^/]+)/")
    if name and name ~= "commons" and not seen[name] then
        if A.isfile("src/addins/" .. name .. "/release.bat") then
            seen[name] = true
            names[#names + 1] = name
        end
    end
end
table.sort(names)

local checkOnly = arg[1] == "--check"

local function finish_current(message)
    print(message)
    if checkOnly then os.exit(3) end
    os.exit(0)
end

local function addin_names(fromRev, toRev)
    local diffText, diffCode = A.capture({
        "git", "diff", "--name-only", fromRev, toRev, "--", "src/addins",
    })
    if diffCode ~= 0 then return nil end
    local found = {}
    local list = {}
    for _, row in ipairs(A.lines(diffText)) do
        local name = row:gsub("\\", "/"):match("^src/addins/([^/]+)/")
        if name and name ~= "commons" and not found[name] then
            if A.isfile("src/addins/" .. name .. "/release.bat") then
                found[name] = true
                list[#list + 1] = name
            end
        end
    end
    return list
end

local function published_sha()
    local ref = A.env("ALPACA_ADDINS")
    if ref == "" then ref = "addins" end
    local msg, msgCode = A.capture({ "git", "log", "-1", "--format=%s", "origin/" .. ref })
    if msgCode ~= 0 then return nil end
    return A.trim(msg):match("^addins: publish (%x+)$")
end

local function zip_is_current()
    if #names == 0 then return true end
    local sha = published_sha()
    if not sha then return false end
    local head, headCode = A.capture({ "git", "rev-parse", "HEAD" })
    if headCode ~= 0 then return false end
    if A.trim(head) == sha then return true end
    local changed = addin_names(sha, "HEAD")
    if not changed then return false end
    return #changed == 0
end

if zip_is_current() then
    finish_current("Add-in zip is current")
end
if checkOnly then
    print("Add-in zip is stale")
    os.exit(0)
end
if not A.windows then A.die("Add-in release.bat runs on Windows") end

-- Strawberry Perl is not long-path aware. A GitLab CI workspace makes the
-- vendored OpenSSL tree in ssh longer than MAX_PATH, and Configure reports
-- those sources as missing. release.bat, cargo and Docker all use this root.
local function short_root()
    local link = "C:\\Temp\\j\\alpaca-addins"
    A.mkdirs("C:\\Temp\\j")
    A.exec("rmdir " .. A.quote(link) .. " >nul 2>&1")
    local code = A.exec("mklink /J " .. A.quote(link) .. " " .. A.quote(A.cwd()))
    if code ~= 0 then A.die("short path for release.bat was not created") end
    return link
end

local build_root = short_root()

local function tail(path, maxBytes)
    local f = io.open(path, "rb")
    if not f then return "" end
    local size = f:seek("end") or 0
    local from = 0
    if size > maxBytes then from = size - maxBytes end
    f:seek("set", from)
    local text = f:read("*a") or ""
    f:close()
    return text:gsub("\r\n", "\n"):gsub("\r", "\n")
end

A.mkdirs(A.out)
for _, name in ipairs(names) do
    print("Rebuilding " .. name)
    io.stdout:flush()
    local log = A.abspath(A.out .. "/release-" .. name .. ".log")
    if A.windows then log = log:gsub("/", "\\") end
    local built = A.exec("pushd " .. A.quote(build_root .. "\\src\\addins\\" .. name) .. " && call release.bat > " .. A.quote(log) .. " 2>&1")
    if built ~= 0 then
        local excerpt = A.trim(tail(log, 8000))
        if excerpt == "" then excerpt = "release.bat завершился с кодом " .. tostring(built) end
        A.write(A.out .. "/comment.md", "<!-- alpaca -->\n\nКомпонента " .. name .. " не собралась. Это ошибка кода, её нужно поправить.\n\n```\n" .. excerpt .. "\n```\n")
        print(excerpt)
        io.stdout:flush()
        os.exit(2)
    end
end
print("Rebuilt " .. table.concat(names, ", "))
os.exit(0)
