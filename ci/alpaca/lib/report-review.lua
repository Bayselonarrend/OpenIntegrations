return function(A)
    local R={}
    local parser="ci/alpaca/lib/gitlab-reports.lua"
    function R.required(rows)
        for _,row in ipairs(rows) do
            if row.path==parser or row.path==A.lib.."/trace-response.lua" or row.path==A.lib.."/response-fields.json" then return true end
        end
        return false
    end

    function R.sample(trace,job)
        local lib=assert(job.name:match("_ru_([%w_]+)$") or job.name:match("_en_([%w_]+)$"))
        local answers,samples=dofile(A.lib.."/trace-response.lua")(A)(trace,lib)
        local lines,expected={},{}
        for atom,n in trace:gmatch("%-> ("..lib.."_[%w_\128-\255]+) %((%d+)%), ") do
            local method=atom:sub(#lib+2)
            if not expected[atom] then
                assert(answers[method],"Missing response for failed method")
                expected[atom]=answers[method]
                lines[#lines+1]=samples[method]:gsub('\n{','\n{\n"message":"PRIVATE_CANARY",',1)
                lines[#lines+1]="ОШИБКА: Тест: <Replay>\nСообщение: [Failed]\n -> "..atom.." ("..n.."), /OPIt_"..lib..".os"
            end
        end
        assert(next(expected),"No failed method with a recognized response")
        return {id=tostring(job.id),name=job.name,trace=table.concat(lines,"\n"),expected=expected}
    end

    -- No checkout, token, network or raw response is exposed to the candidate.
    function R.run(cases,files)
        local input={"local files={}"}
        for path,text in pairs(files) do
            input[#input+1]=string.format("files[%q]=%q",path,text)
        end
        input[#input+1]="local function replay(...)\n"..assert(A.read(A.lib.."/report-replay.lua")).."\nend"
        input[#input+1]=string.format("replay(files,%q)",A.json.encode(cases))
        local tmp=A.temp("replay")
        A.write(tmp,table.concat(input,"\n"))
        local code=A.exec(A.argv({"docker","run","--rm","-i","--pull=never","--network=none","--read-only",
            "--cap-drop=ALL","--security-opt=no-new-privileges","--user=65534:65534","--memory=96m","--pids-limit=12",
            "--log-driver=none","--entrypoint=timeout","opi-sync-runner:19.7","15","lua","-"})
            .." < "..A.quote(tmp).." > "..(A.windows and "NUL" or "/dev/null").." 2>&1")
        os.remove(tmp)
        return code==0
    end

    function R.check(G,issue,sha,rows)
        local cases,lines={},{}
        local rev={}
        for _,r in ipairs(rows) do rev[r.path]=true end
        local files={}
        for _,path in ipairs({parser,A.lib.."/json.lua",A.lib.."/trace-response.lua",A.lib.."/response-fields.json"}) do
            if rev[path] then
                local text,status=A.capture({"git","show",sha..":"..path})
                assert(status==0,"Missing candidate file")
                files[path]=text
            else
                files[path]=assert(A.read(path))
            end
        end
        for pipe,name,id in issue.body:gmatch("pipeline #(%d+) · `([%w_]+)` · job #(%d+)") do
            local job=G.api("/jobs/"..id)
            assert(job.status=="failed" and tostring(job.pipeline.id)==pipe and job.name==name and #cases<12)
            local case=R.sample(G.api("/jobs/"..id.."/trace","GET",nil,false,true),job)
            cases[#cases+1]=case
            for method,summary in pairs(case.expected) do
                lines[#lines+1]="#"..id.." "..method.." "..summary
            end
        end
        assert(#cases>0,"Missing original jobs")
        table.sort(lines)
        return R.run(cases,files),table.concat(lines,"\n")
    end
    function R.evidence(result,text,role)
        if not result.passed or result.details=="" then return false end
        for id in result.details:gmatch("#(%d+)") do
            if A.read(A.out.."/reviewed-job-"..id)~=result.sha or not text:match("#"..id.."%f[%D]") then return false end
        end
        for value in result.details:gmatch("=([%w_]+)") do
            if not text:find(value,1,true) then return false end
        end
        return role~="analyze" or (text:find("Исходная цель",1,true) and text:find("Осталось",1,true)~=nil)
    end
    return R
end
