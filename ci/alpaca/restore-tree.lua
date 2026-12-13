local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local feelings = A.feelings_snapshot()
local notes = A.notes_snapshot()
A.run({ "git", "checkout", "-f", "--", "." })
A.run({ "git", "clean", "-fd", "-e", "/ci/alpaca/out", "-e", "ci/alpaca/out" })
A.run({ "git", "checkout", "-f", "origin/main", "--", "ci/alpaca" })
A.run({ "git", "reset", "-q", "HEAD", "--", "ci/alpaca" })
A.hide_overlay()
A.feelings_restore(feelings)
A.notes_restore(notes)
os.exit(0)
