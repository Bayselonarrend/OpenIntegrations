-- The T3 provider environment and the YAxUnit databases have separate leases.
-- mkdir is exclusive on both platforms. A killed worker leaves a visible
-- owner rather than silently handing an active resource to a second job.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local T = dofile(A.lib .. "/t3.lua")(A)
local resource = arg[2] or "provider"
if resource ~= "provider" and resource ~= "yaxunit" then A.die("Unknown lease") end
local path = T.home() .. "/alpaca-" .. resource .. ".lock"
local owner = A.env("BUILD_TAG")
if owner == "" then A.die("Missing GitLab CI BUILD_TAG") end
local file = path .. "/owner"
if arg[1]=="cleanup" then
    -- The Runner also calls after_script for a cancelled job. Never touch another session.
    if A.env("CI_PROJECT_DIR")~="" then
        os.remove(A.env("CI_PROJECT_DIR")..".tmp/opi-"..A.env("CI_JOB_ID")..".key")
    end
    assert(A.run({"lua","ci/alpaca/clear-secrets.lua"})==0)
    if A.read(file)~=owner then return end
    A.run({"lua","ci/alpaca/scrub-t3.lua"})
    arg[1]="release"
end
if arg[1] == "acquire" then
    local deadline = os.time() + (resource == "yaxunit" and 7200 or 1800)
    repeat
        if A.exec("mkdir " .. A.quote(path) .. (A.windows and " 2>nul" or " 2>/dev/null")) == 0 then
            A.write(file, owner)
            os.exit(0)
        end
        local stale=(A.read(file) or ""):match("^gitlab%-(%d+)$")
        if stale and A.env("GITLAB_CI")=="true" and stale~=A.env("CI_JOB_ID") then
            local G=dofile(A.lib.."/gitlab.lua")(A)
            local job=G.api("/jobs/"..stale)
            local terminal={failed=true,canceled=true,success=true}
            -- Elect a single cleaner. An active or unverifiable job keeps its lease.
            if terminal[job.status] and A.read(file)=="gitlab-"..stale then
                local tomb=path..".finished-"..stale
                if os.rename(path,tomb) then
                    assert(A.read(tomb.."/owner")=="gitlab-"..stale)
                    assert(os.remove(tomb.."/owner"))
                    assert(A.exec("rmdir "..A.quote(tomb))==0)
                end
            end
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
