-- Manual protected pipeline. Verify both sets of installers before changing public endpoints.
local O=dofile("ci/lib/os.lua")
local env=O.env
local job=env("CI_JOB_NAME")
local version=dofile("ci/lib/json.lua").decode(O.read("ci/config.json")).primary.value.version.value
assert(version:match("^%d+%.%d+%.%d+$"))
local function run(...)
    assert(O.run({...})==0,tostring((...)).." failed")
end
if job=="CheckOPM" then
    assert(env("OPM_TOKEN")~="","Missing OPM_TOKEN")
elseif job=="ValidateRelease" then
    run("python","ci/lua/release_guard.py","collect")
elseif job=="PublishDocs_ru" or job=="PublishDocs_en" then
    run("oscript","ci/os/DocsDeployScript.os","release",job:sub(-2))
elseif job=="PublishGit" then
    run("oscript","ci/os/ReleaseTagger.os",env("CI_COMMIT_SHA"))
    run("oscript","ci/os/ReleasePublisher.os")
elseif job=="PublishOPM" then
    run("python","ci/lua/release_guard.py","verify")
    assert(env("OPM_TOKEN")~="","Missing OPM_TOKEN")
    for _,name in ipairs({"oint","oint-cli"}) do
        local file="big-floppa-out/"..version.."/"..name.."-"..version.."_ru.ospx"
        assert(O.exec('call opm push --token "%OPM_TOKEN%" --channel stable --file '..file)==0,"OPM failed")
    end
elseif job=="SourceForge" then
    run("python","ci/lua/release_guard.py","verify")
    run("oscript","ci/os/internal/Classes/SourceForgeUploader.os")
else error("Unknown publication job") end
