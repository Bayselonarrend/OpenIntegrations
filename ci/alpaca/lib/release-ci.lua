-- Translate the release checklist into typed inputs, never execute job names as commands.
return function(step,state)
    local inputs={}
    local branch=step.branch=="release" and state.branch or "main"
    if step.kind=="tests" then
        local platforms={OsWin="os",OsDeb="os_deb",OsRpm="os_rpm",CliWin="cli",CliDeb="cli_deb",
            CliRpm="cli_rpm",["1cWin"]="1c",["1cfWin"]="1cf"}
        for _,job in ipairs(step.jobs) do
            local target,lang=job:match("^OPITest/OpiFullTest/Opi(%w+)(%u%l)$")
            assert(lang=="En" or lang=="Ru",job)
            inputs[#inputs+1]={mode="tests",suite=assert(platforms[target],job),language=lang:lower(),
                branch=branch,library="all",release_job=tostring(assert(state.gitlab.package))}
        end
    elseif step.kind=="publish" then
        assert(step.job=="Publish" and state.mergedSha)
        inputs[1]={mode="publish",release_job=tostring(assert(state.gitlab.package))}
    elseif step.kind=="jenkins" then
        local mode=({BigFloppa="build",["OpiBuild/OpiMain"]="generate",["OpiBuild/OpiRelease"]="package"})[step.job]
        if step.id=="docs-test" then
            assert(table.concat(step.jobs,",")=="OpiDocs/OpiDocsTestRu,OpiDocs/OpiDocsTestEn")
            mode="docs"
        end
        local data={mode=assert(mode,step.id),branch=branch}
        local flags={UPLOAD_ARTIFACTS=true,SKIP_DB_UPDATE=true,REBUILD_ADDINS=true}
        for _,row in ipairs(step.flags or {}) do
            local key,value=row:match("^([A-Z_]+)=(%a+)$")
            assert(flags[key] and (value=="true" or value=="false"),row)
            data[key:lower()]=value=="true"
        end
        inputs[1]=data
    end
    return inputs
end
