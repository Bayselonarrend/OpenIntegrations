-- Polina commits only the test scope. Everything else the session touched is
-- restored, like drop-author-tests.lua does for the author.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local function allowed(path)
    path = tostring(path or ""):gsub("\\", "/")
    if path:match("^src/ru/BSL/Tests/") then return true end
    if path == "data.sqlite.gpg" then return true end
    if path:match("^service/dictionaries/") then return true end
    if path:match("^%.agents/notes/") then return true end
    if path == "ci/alpaca/agents/polina/feelings.txt" then return true end
    return false
end

local text, code = A.capture({ "git", "status", "--porcelain" })
if code ~= 0 then os.exit(code) end
local dropped = {}
for _, line in ipairs(A.lines(text)) do
    local path = line:match("^.. (.+)$")
    if path then
        local arrow = path:match(" %-> (.+)$")
        if arrow then path = arrow end
        path = path:gsub("^\"", ""):gsub("\"$", "")
        if not allowed(path) then dropped[#dropped + 1] = path end
    end
end
for _, path in ipairs(dropped) do
    A.run({ "git", "checkout", "-q", "--", path })
    A.run({ "git", "clean", "-fd", "--", path })
end
if #dropped > 0 then
    print("Dropped outside the test scope: " .. table.concat(dropped, ", "))
end
os.exit(0)
