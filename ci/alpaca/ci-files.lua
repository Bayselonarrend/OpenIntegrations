local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local function allowed(path)
    path = tostring(path or ""):gsub("\\", "/")
    if path:match("^ci/alpaca/out/") then return true end
    return A.nikita_path(path)
end

local text, code = A.capture({ "git", "-c", "core.quotepath=false", "status", "--porcelain", "-uall", "--no-renames" })
if code ~= 0 then os.exit(code) end
local bad = {}
local sensitive = false
for _, line in ipairs(A.lines(text)) do
    local path = line:match("^.. (.+)$")
    if path then
        local arrow = path:match(" %-> (.+)$")
        if arrow then path = arrow end
        path = path:gsub("^\"", ""):gsub("\"$", "")
        if (path:match("^ci/") and not A.is_feelings(path)) or path:match("^%.agents/skills/")
            or path == ".gitlab-ci.yml" or path == "AGENTS.md" or path == "service/release-checklist.json" then sensitive = true end
        if not allowed(path) then bad[#bad + 1] = path end
    end
end
if #bad > 0 then
    A.die("Files outside ci, service, .agents and AGENTS.md: " .. table.concat(bad, ", "))
end
if sensitive then
    A.atomic(A.out .. "/open-pr.txt", "yes\n")
    print("CI or agent policy changed: requiring a draft PR")
end
os.exit(0)
