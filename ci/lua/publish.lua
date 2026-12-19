-- Manual protected pipeline. Verify both sets of installers before changing public endpoints.
local O=dofile("ci/lib/os.lua")
local env=O.env
local job=env("CI_JOB_NAME")
local version=dofile("ci/alpaca/lib/json.lua").decode(O.read("ci/config.json")).primary.value.version.value
assert(version:match("^%d+%.%d+%.%d+$"))
local function run(...)
    assert(O.run({...})==0,tostring((...)).." failed")
end
if job=="CheckOPM" then
    assert(env("OPM_TOKEN")~="","Missing OPM_TOKEN")
elseif job=="ValidateRelease" then
    local id=env("RELEASE_JOB")
    assert(id:match("^%d+$"))
    local root="big-floppa-out/"..version.."/"
    O.mkdirs(root)
    local header=env("CI_PROJECT_DIR")..".tmp/job-"..env("CI_JOB_ID")
    O.write(header,"JOB-TOKEN: "..env("CI_JOB_TOKEN").."\n")
    local ok,err=pcall(function()
        for _,lang in ipairs({"ru","en"}) do
            for _,file in ipairs({"oint_"..version.."_installer_"..lang..".exe",
                "oint_"..version.."_all_"..lang..".deb","oint-"..version.."-1.noarch_"..lang..".rpm"}) do
                local url=env("CI_API_V4_URL").."/projects/"..env("CI_PROJECT_ID").."/jobs/"..id.."/artifacts/"..root..file
                run("curl.exe","-fsS","-H","@"..header,"-o",root..file,url)
            end
        end
    end)
    assert(os.remove(header))
    assert(ok,err)
elseif job=="PublishDocs_ru" or job=="PublishDocs_en" then
    run("oscript","ci/os/DocsDeployScript.os","release",job:sub(-2))
elseif job=="PublishGit" then
    run("oscript","ci/os/ReleaseTagger.os",env("CI_COMMIT_SHA"))
    run("oscript","ci/os/ReleasePublisher.os")
elseif job=="PublishOPM" then
    assert(env("OPM_TOKEN")~="","Missing OPM_TOKEN")
    for _,name in ipairs({"oint","oint-cli"}) do
        local dir=name=="oint" and "OInt" or "cli"
        local file=name.."-"..version..".ospx"
        local cmd="cd /d src/ru/"..dir.." && call opm build"
        if name=="oint" then cmd=cmd.." && call opm install -f "..file end
        assert(O.exec(cmd..' && call opm push --token "%OPM_TOKEN%" --channel stable --file '..file)==0,"OPM failed")
    end
elseif job=="SourceForge" then
    run("oscript","ci/os/internal/Classes/SourceForgeUploader.os")
else error("Unknown publication job") end
