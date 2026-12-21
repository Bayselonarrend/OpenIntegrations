-- Structured CI metadata plus a short redacted failure excerpt from job traces.
-- Raw logs, credentials and service responses stay in GitLab.
return function(A,G,directive,mr,issue,diagnose)
    local refs,seen,wanted={},{},{}
    local function collect(body)
        body=tostring(body or ""):lower()
        if body:match("pipeline%s*#%d+") or body:match("/%-/pipelines/%d+") then
            for id in body:gmatch("job%s*#(%d+)") do wanted[id]=true end
            for id in body:gmatch("/%-/jobs/(%d+)") do wanted[id]=true end
        end
        for id in body:gmatch("pipeline%s*#(%d+)") do
            if not seen[id] and #refs<4 then
                seen[id]=true
                refs[#refs+1]="pipeline#"..id
            end
        end
        for id in body:gmatch("/%-/pipelines/(%d+)") do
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
    -- Keep diagnostic structure only. The generic MCP redactor cannot remove
    -- arbitrary test credentials, user data, file paths or HTTP payloads.
    local function safeValue(v)
        if v=="" then return "<empty>" end
        if v:match("^%d%d?%d?$") then return v end
        for _,word in ipairs({"True","False","Undefined","Null","String","Number","Map","Array","Structure","Boolean"}) do
            if v==word then return v end
        end
        local prefix=v:match("^https?,https?://") or v:match("^https?://")
        return prefix and prefix.."…" or "<hidden>"
    end
    local function message(line)
        local actual,expected=line:match("проверяемое значение %((.-)%) РАВНО %((.-)%)%.")
        if actual then
            local extra=""
            local scheme,rest=actual:match("^(https?,)(https?://.*)$")
            if scheme and rest==expected then
                extra=" (лишний префикс "..scheme..")"
            end
            return "[Failed] получено "..safeValue(actual)..", ожидалось "..safeValue(expected)..extra
        end
        local got,need=line:match("тип %- ([%w_]+)%) имеет тип %(([%w_]+)%)")
        if got then return "[Failed] тип "..safeValue(got)..", ожидался "..safeValue(need) end
        for _,literal in ipairs({"является ЗАПОЛНЕННЫМ","Value is not of object type","Index is out of range",
            "Object property is not found","Invalid type of argument","Не удалось получить файл!",
            "service account data is not valid JSON","данные service аккаунта не являются валидным JSON",
            "Connection refused","Connection timed out","certificate verify failed"}) do
            if line:find(literal,1,true) then return literal end
        end
        local n=line:match("Error in line: (%d+)")
        return n and ("Ошибка OneScript, строка "..n) or "Сообщение скрыто: неизвестный формат"
    end
    local function excerpt(trace,lib)
        local out,current,check={},nil,nil
        local function flush()
            if not current then return end
            local c=current
            out[#out+1]=c.test.." | "..(c.atom or "метод неизвестен").." | "..(c.check or "нет проверки в стеке")
                .." | "..(c.msg or "нет сообщения")
            current=nil
        end
        for raw in trace:gmatch("[^\r\n]+") do
            local line=raw:gsub("\27%[[%d;]*[%a]",""):gsub("^%d%d%d%d%-%d%d%-%d%dT[%d:%.]+Z%s+%d%d%a%s+","")
            local frame,num=line:match(" / Метод ([%w_\128-\255]+) / Строка (%d+)")
            if frame and #frame<=160 and (frame:find("Проверка_"..lib.."_",1,true)==1
                    or frame:find("Check_"..lib.."_",1,true)==1) then
                check=frame.." ("..num..")"
            end
            local test=line:match("^ОШИБКА: Тест: <([%w_\128-\255]+)>")
            if test then
                flush()
                if #out>=12 then break end
                current={test=A.clip(test,160),check=check}
                check=nil
            elseif current and not current.msg and line:find("Сообщение:",1,true)==1 then
                current.msg=message(line)
            elseif current and not current.atom then
                local name,n=line:match("^%s*%-> ([%w_\128-\255]+) %((%d+)%), ")
                if name and #name<=160 and name:find(lib.."_",1,true)==1
                    and line:find("OPIt",1,true) then current.atom=name.." ("..n..")" end
            end
        end
        flush()
        return out
    end
    local function appendJobs(path,lines)
        if #lines>=100 then return end
        local jobs=G.list(path.."/jobs")
        local function selected(j) return wanted[tostring(j.id)] or false end
        table.sort(jobs,function(a,b)
            if selected(a)~=selected(b) then return selected(a) end
            return a.id>b.id
        end)
        for _,job in ipairs(jobs) do
            if job.status~="success" and job.status~="skipped" then
                local header=job.name.." #"..job.id.." "..job.status.." "..tostring(job.failure_reason or "")
                lines[#lines+1]=header
                local lib=job.name:match("^[%w_]+_ru_([%w_]+)$") or job.name:match("^[%w_]+_en_([%w_]+)$")
                if diagnose and lib and job.status=="failed" and (not next(wanted) or selected(job)) then
                    local ok,trace=pcall(G.api,"/jobs/"..job.id.."/trace","GET",nil,true,true)
                    local details=ok and type(trace)=="string" and excerpt(trace,lib) or {}
                    if #details==0 then lines[#lines+1]=header.." | нет доступной диагностики в журнале" end
                    for _,detail in ipairs(details) do
                        lines[#lines+1]=header.." | "..detail
                        if #lines>=100 then return end
                    end
                end
                if #lines>=100 then return end
            end
        end
    end
    local function describe(ref)
        local path="/pipelines/"..ref:match("%d+$")
        local p=G.api(path)
        local lines={ref,p.status.." "..p.sha}
        appendJobs(path, lines)
        for _,bridge in ipairs(G.list(path.."/bridges")) do
            local child=bridge.downstream_pipeline
            if type(child)=="table" then
                lines[#lines+1]=bridge.name.." pipeline #"..child.id.." "..child.status
                if child.status=="failed" and child.id then
                    appendJobs("/pipelines/"..child.id, lines)
                end
            end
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
