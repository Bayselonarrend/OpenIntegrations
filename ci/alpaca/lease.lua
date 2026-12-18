-- The T3 provider environment and the YAxUnit databases have separate leases.
-- mkdir is exclusive on both platforms. A killed worker leaves a visible
-- owner rather than silently handing an active resource to a second job.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local T = dofile(A.lib .. "/t3.lua")(A)
local resource = arg[2] or "provider"
if resource ~= "provider" and resource ~= "yaxunit" then A.die("Unknown lease") end
local path = T.home() .. "/alpaca-" .. resource .. ".lock"
local owner = A.env("BUILD_TAG")
if owner == "" then A.die("Missing Jenkins BUILD_TAG") end
local file = path .. "/owner"
if arg[1] == "acquire" then
    local deadline = os.time() + (resource == "yaxunit" and 7200 or 1800)
    repeat
        if A.exec("mkdir " .. A.quote(path) .. (A.windows and " 2>nul" or " 2>/dev/null")) == 0 then
            A.write(file, owner)
            os.exit(0)
        end
        A.sleep(5)
    until os.time() >= deadline
    A.die(resource .. " lock held by " .. (A.read(file) or "unknown job"))
elseif arg[1] == "release" then
    if A.read(file) ~= owner then A.die("Wrong " .. resource .. " lock owner") end
    assert(os.remove(file))
    os.exit(A.exec("rmdir " .. A.quote(path)))
end
A.die("Expected acquire or release")
