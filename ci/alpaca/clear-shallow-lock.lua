-- Drop a leftover .git/shallow.lock so the next depth-limited fetch can start.
-- Exit 0 when there is nothing to remove or a live git process still holds the file.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

if A.clear_shallow_lock() then
    print("Removed stale shallow.lock")
end
os.exit(0)
