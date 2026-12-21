-- Keep verification of an agent branch separate from standalone runs on main.
return function(G)
    local M={}
    local suites={os=true,os_deb=true,os_rpm=true,cli=true,cli_deb=true,cli_rpm=true,["1c"]=true,["1cf"]=true}
    local terminal={failed=true,success=true,canceled=true,skipped=true}
    function M.groups(since)
        assert(since:match("^%d%d%d%d%-%d%d%-%d%d$"))
        local groups,bySha={},{}
        for _,p in ipairs(G.list("/pipelines?name=tests&ref=main&created_after="..since)) do
            if p.name=="tests" and p.ref=="main" and (p.source=="api" or p.source=="web") then
                assert(#p.sha==40 and p.sha:match("^%x+$"))
                local group=bySha[p.sha]
                if not group then
                    group={sha=p.sha,failed={},active=0}
                    groups[#groups+1]=group
                    bySha[p.sha]=group
                end
                if not terminal[p.status] then group.active=group.active+1 end
                if p.status=="failed" then group.failed[#group.failed+1]=p.id end
            end
        end
        for _,p in ipairs(G.list("/pipelines?source=pipeline&status=failed&ref=main&created_after="..since)) do
            local agent,issue=tostring(p.name):match("^Alpaca · (%a+) · #(%d+) · agent$")
            if (agent=="vitaly" or agent=="polina") and p.source=="pipeline" and p.ref=="main"
                and p.status=="failed" and #p.sha==40 and p.sha:match("^%x+$") then
                groups[#groups+1]={sha=p.sha,failed={p.id},active=0,agent=agent,issue=tonumber(issue)}
            end
        end
        return groups
    end

    function M.collect(group)
        local rows,byLib={},{}
        group.interrupted={}
        local function add(lib,job,pid)
            if not byLib[lib] then
                byLib[lib]={lib=lib,jobs={}}
                rows[#rows+1]=byLib[lib]
            end
            local jobs=byLib[lib].jobs
            jobs[#jobs+1]={name=job.name,id=job.id,pipeline=pid,methods=job.methods or {}}
        end
        for _,id in ipairs(group.failed) do
            local child
            local bridge=group.agent and "Build_"..group.agent or "tests"
            for _,b in ipairs(G.list("/pipelines/"..id.."/bridges")) do
                local c=b.downstream_pipeline
                if b.name==bridge and type(c)=="table" and (not group.agent or
                    (c.project_id==1 and c.source=="parent_pipeline" and c.ref=="main"
                    and c.sha==group.sha and c.status=="failed")) then child=c end
            end
            if child then
                assert(child.sha==group.sha and child.ref=="main" and child.status=="failed")
                local path="/pipelines/"..child.id
                local report=G.api(path.."/test_report","GET",nil,true)
                local methods,failedSuites={},{}
                for _,suite in ipairs(report and report.test_suites or {}) do
                    for _,case in ipairs(suite.test_cases or {}) do
                        if case.status=="failed" or case.status=="error" then
                            local key=tostring(case.classname):gsub("%.","_")
                            failedSuites[key]=true
                            methods[key]=methods[key] or {}
                            -- Only identifiers, never messages, output, URLs or commands.
                            if type(case.name)=="string" and #case.name<=240 and case.name:match("^[%w_\128-\255]+$") then
                                table.insert(methods[key],case.name)
                            end
                        end
                    end
                end
                for _,job in ipairs(G.list(path.."/jobs?scope=failed")) do
                    local suite,lang,lib=job.name:match("^([%w_]+)_([a-z][a-z])_([%w_]+)$")
                    if job.status=="failed" then
                        if job.failure_reason=="server_timeout_running" then
                            -- GitLab lost the runner. There is no test verdict to delegate.
                            table.insert(group.interrupted,job.id)
                        elseif group.agent and (not suites[suite] or not failedSuites[job.name]
                            or job.failure_reason~="script_failure") then
                            -- Finish owns preparation, runner failures and missing test verdicts.
                        elseif suites[suite] and (lang=="ru" or lang=="en") then
                            if suite~="1c" and suite~="1cf" then job.methods=methods[job.name] end
                            add(lib,job,child.id)
                        elseif job.name=="PrepareTests" or job.name=="SaveTestData" then
                            add("CI",job,child.id)
                        else error("Unknown failed job #"..job.id) end
                    end
                end
            elseif not group.agent then
                add("CI",{name="tests",id=0},id)
            end
        end
        if not group.agent then rows=dofile("ci/alpaca/lib/triage-causes.lua")(G,rows) end
        table.sort(rows,function(a,b)
            local function priority(r) return r.cause and r.cause.stand and 1 or 0 end
            if priority(a)~=priority(b) then return priority(a)>priority(b) end
            return #a.jobs>#b.jobs or (#a.jobs==#b.jobs and a.lib<b.lib)
        end)
        return rows
    end
    function M.summary(row)
        local lines={}
        if row.cause then lines[1]=row.cause.detail.."\n" end
        for _,j in ipairs(row.jobs) do
            local text="- pipeline #"..j.pipeline.." · `"..j.name.."`"
            if j.id>0 then text=text.." · job #"..j.id end
            if #j.methods>0 then
                text=text.." · `"..table.concat(j.methods,"`, `",1,math.min(#j.methods,8)).."`"
                if #j.methods>8 then text=text.." (+"..(#j.methods-8)..")" end
            else text=text.." · нет детализации по методам" end
            lines[#lines+1]=text
        end
        return table.concat(lines,"\n")
    end
    return M
end
