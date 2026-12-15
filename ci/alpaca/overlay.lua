-- Re-apply the main overlay of ci/alpaca and the add-in tooling.
-- The issue branch keeps the copy from the day it was cut; pipeline scripts and
-- agent profiles run from main. publish-addins round-trips an orphan branch:
-- `git reset` drops the skip-worktree bits and `git checkout -f <branch>` puts
-- the branch's old ci/alpaca back over the overlay. Later stages (BigFloppa,
-- Tests) must read main's scripts and agent models, so the overlay is restored.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."

-- Bootstrap before loading the helpers: the working copy of lib may be the
-- branch's old one. Clear skip bits so checkout can overwrite, then take main's
-- ci/alpaca (lib included) into the working tree.
local listed = io.popen("git ls-files -v -- ci/alpaca")
if listed then
    for line in listed:lines() do
        if line:sub(1, 2) == "S " then
            os.execute('git update-index --no-skip-worktree -- "' .. line:sub(3) .. '"')
        end
    end
    listed:close()
end
if os.execute("git checkout -f origin/main -- ci/alpaca") ~= 0 then os.exit(1) end

local A = dofile(dir .. "/lib/alpaca.lua")

local function git(args)
    local code = A.run(args)
    if code ~= 0 then os.exit(code) end
end

git({ "git", "reset", "-q", "HEAD", "--", "ci/alpaca" })
local files, filesCode = A.capture({ "git", "ls-files", "--", "ci/alpaca" })
if filesCode ~= 0 then os.exit(filesCode) end
for _, file in ipairs(A.lines(files)) do
    if file ~= "" then
        if A.is_feelings(file) then
            git({ "git", "update-index", "--no-skip-worktree", "--", file })
            git({ "git", "checkout", "HEAD", "--", file })
        else
            git({ "git", "update-index", "--skip-worktree", "--", file })
        end
    end
end

local overlay = A.overlay_tooling()
if overlay ~= 0 then os.exit(overlay) end
A.hide_overlay()
os.exit(0)
