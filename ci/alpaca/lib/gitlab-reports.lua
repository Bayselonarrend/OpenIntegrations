-- Export only structured metadata. Raw traces, credentials and test output stay in GitLab.
return function(A,G,directive,mr,issue)
    local refs,seen={},{}
    local function collect(body)
        for id in tostring(body or ""):lower():gmatch("pipeline%s*#(%d+)") do
            if not seen[id] and #refs<4 then
                seen[id]=true
                refs[#refs+1]="pipeline#"..id
            end
        end
        for id in tostring(body or ""):gmatch("/%-%/pipelines/(%d+)") do
            if not seen[id] and #refs<4 then
                seen[id]=true
                refs[#refs+1]="pipeline#"..id
            end
        end
    end
    collect(directive.body)
    for _,topic in ipairs({mr or {},issue or {}}) do
        local notes=topic.comments or {}
        for i=#notes,1,-1 do
            if A.trusted(notes[i].author.login) then collect(notes[i].body) end
        end
    end
    local function describe(ref)
        local path="/pipelines/"..ref:match("%d+$")
        local p=G.api(path)
        local lines={ref,p.status.." "..p.sha}
        for _,job in ipairs(G.list(path.."/jobs")) do
            if job.status~="success" and job.status~="skipped" then
                lines[#lines+1]=job.name.." #"..job.id.." "..job.status.." "..tostring(job.failure_reason or "")
            end
        end
        for _,bridge in ipairs(G.list(path.."/bridges")) do
            local child=bridge.downstream_pipeline
            if type(child)=="table" then lines[#lines+1]=bridge.name.." pipeline #"..child.id.." "..child.status end
        end
        local report=G.api(path.."/test_report","GET",nil,true)
        for _,suite in ipairs(report and report.test_suites or {}) do
            for _,case in ipairs(suite.test_cases or {}) do
                if case.status=="failed" or case.status=="error" then
                    lines[#lines+1]=A.clip(suite.name.." / "..case.name,240)
                    if #lines>=100 then return table.concat(lines,"\n") end
                end
            end
        end
        return table.concat(lines,"\n")
    end
    for i,ref in ipairs(refs) do
        local ok,text=pcall(describe,ref)
        A.atomic(A.out.."/report-"..i..".txt",ok and text or ref.."\nReport unavailable")
    end
    return refs
end
