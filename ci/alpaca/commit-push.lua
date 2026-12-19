local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)

local issue = A.issue()
local branch = A.branch()
A.mkdirs(A.out)

local function git_exit(args)
    local code = A.run(args)
    if code ~= 0 then os.exit(code) end
end

local tracked = A.capture({ "git", "ls-files", "*dependencies.log" })
for _, log in ipairs(A.lines(tracked)) do
    if log ~= "" then A.run({ "git", "checkout", "-q", "--", log }) end
end

A.run({ "git", "checkout", "-q", "--", "src/ru/OInt", "src/en" })
A.run({ "git", "clean", "-fd", "--", "src/ru/OInt", "src/en" })
A.redact_changes()
git_exit({ "git", "add", "-A" })
if A.isdir("ci/alpaca/out") then A.run({ "git", "reset", "-q", "--", "ci/alpaca/out" }) end

local indexed = A.capture({ "git", "ls-files", "--", "src/addins" })
for _, path in ipairs(A.lines(indexed)) do
    local norm = path:gsub("\\", "/")
    if norm:match("^src/addins/.+/artifacts/.+") then
        git_exit({ "git", "rm", "-q", "--cached", "--", path })
    end
end

-- Local test runs write tracked documentation and new reports, including Unicode paths.
local C = dofile(A.lib .. "/changes.lua")(A)
local staged, status = A.capture({ "git", "diff", "--cached", "--no-renames", "--name-only", "-z" })
assert(status == 0, "Cannot inspect staged paths")
local exclude = {}
for path in staged:gmatch("[^%z]+") do
    if C.generated(path) or path:match("dependencies%.log$") then exclude[#exclude+1] = path end
end
if #exclude > 0 then
    local file = A.temp("generated")
    A.write(file, table.concat(exclude, "\0") .. "\0")
    git_exit({ "git", "--literal-pathspecs", "reset", "-q", "--pathspec-from-file=" .. file, "--pathspec-file-nul", "HEAD" })
    os.remove(file)
    print("Excluded generated files: " .. #exclude)
end

assert(A.run({"git","diff","--cached","--quiet","--","data.sqlite","data.sqlite-*","data.sqlite.tmp"})==0,
    "Unencrypted test data cannot be committed")
local quiet = A.run({ "git", "diff", "--cached", "--quiet" })
if quiet == 0 then
    print("NO_CHANGES")
    os.exit(2)
end
if quiet > 1 then os.exit(quiet) end

local msgFile = A.out .. "/commit-msg.txt"
local msg = A.trim(A.read(msgFile) or "")
if #msg > 4000 then msg = A.trim(A.clip(msg, 4000)) end
if msg == "" then
    local title=A.trim(G.view(false,issue).title:gsub("[\r\n]+"," "))
    if title == "" then title = "Issue " .. issue end
    msg = title
end
local redacted
msg, redacted = A.redact(A.trim(msg))
if redacted > 0 then print("Removed Jenkins MCP token from the commit message") end
A.write(msgFile, msg .. "\n")

local agent = A.agent(A.env("ALPACA_AGENT"))
local code = A.with_identity(agent, function()
    return A.run({ "git", "commit", "-F", msgFile })
end)
if code ~= 0 then os.exit(code) end
git_exit({ "git", "push", "origin", "HEAD:" .. branch })
print("PUSHED")
os.exit(0)
