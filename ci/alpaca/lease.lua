-- Provider environment is shared by all the projects of this T3 service.
-- mkdir is exclusive on both platforms. A killed worker leaves a visible
-- owner rather than silently handing an active provider to a second job.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local T = dofile(A.lib .. "/t3.lua")(A)
local path = T.home() .. "/alpaca-provider.lock"
local owner = A.env("BUILD_TAG")
if owner == "" then A.die("Missing Jenkins BUILD_TAG") end
local file = path .. "/owner"
if arg[1] == "acquire" then
    local deadline = os.time() + 1800
    repeat
        if A.exec("mkdir " .. A.quote(path) .. (A.windows and " 2>nul" or " 2>/dev/null")) == 0 then
            A.write(file, owner)
            os.exit(0)
        end
        A.sleep(5)
    until os.time() >= deadline
    A.die("Provider lock held by " .. (A.read(file) or "unknown job"))
elseif arg[1] == "release" then
    if A.read(file) ~= owner then A.die("Wrong provider lock owner") end
    assert(os.remove(file))
    os.exit(A.exec("rmdir " .. A.quote(path)))
end
A.die("Expected acquire or release")
