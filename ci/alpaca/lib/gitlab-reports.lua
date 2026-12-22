-- Structured CI metadata plus a short redacted failure excerpt from job traces.
-- Raw logs, credentials and service responses stay in GitLab.
return function(A,G,directive,mr,issue,diagnose,priority)
    local refs,seen,wanted={},{},{}
    local remaining=12
    local builds={OpiRelease=true,Prepare=true,Commit=true,OpiCliCheck=true,OpiBaseUpdate=true,IntermediateResultProcessingCheck=true}
    local limit=math.max(4,math.min(13,#(priority or {})))
    local names={}
    for name in pairs(builds) do names[name:lower()]=true end
    local function collect(body)
        body=tostring(body or ""):lower()
        if body:match("pipeline%s*#%d+") or body:match("/%-/pipelines/%d+") then
            for name,id in body:gmatch("([%w_]+)%s+%(?#(%d+)") do
                if names[name] or name:match("_ru_") or name:match("_en_") then wanted[id]=true end
            end
            for id in body:gmatch("job%s*#(%d+)") do wanted[id]=true end
            for id in body:gmatch("/%-/jobs/(%d+)") do wanted[id]=true end
            -- Comments often name a job as os_en_HTTP #3342 or os_en_HTTP (#3342).
            for id in body:gmatch("[%w]+_[%w_]+%s+#(%d+)") do wanted[id]=true end
            for id in body:gmatch("[%w]+_[%w_]+%s*%(%s*#(%d+)%s*%)") do wanted[id]=true end
        end
        for id in body:gmatch("pipeline%s*#(%d+)") do
            if not seen[id] and #refs<limit then
                seen[id]=true
                refs[#refs+1]="pipeline#"..id
            end
        end
        for id in body:gmatch("/%-/pipelines/(%d+)") do
            if not seen[id] and #refs<limit then
                seen[id]=true
                refs[#refs+1]="pipeline#"..id
            end
        end
    end
    for _,body in ipairs(priority or {}) do collect(body) end
    if issue and issue.confidential and (issue.body or ""):find("<!-- opi-triage ",1,true) then collect(issue.body) end
    collect(directive.body)
    for _,topic in ipairs({mr or {},issue or {}}) do
        local notes=topic.comments or {}
        for i=#notes,1,-1 do
            if A.trusted(notes[i].author.login) then collect(notes[i].body) end
        end
    end
    if mr and mr.number and type(mr.headRefOid)=="string" and #refs<limit then
        local ok,rows=pcall(G.api,"/merge_requests/"..mr.number.."/pipelines?per_page=20","GET",nil,true)
        if ok and type(rows)=="table" then
            for _,row in ipairs(rows) do
                if row.id and row.sha==mr.headRefOid then collect("pipeline #"..row.id);break end
            end
        end
    end
    -- Keep diagnostic structure only. The generic MCP redactor cannot remove
    -- arbitrary test credentials, user data, file paths or HTTP payloads.
    local function safeValue(v)
        if v=="" then return "<empty>" end
        if v:match("^%d%d?%d?$") then return v end
        for _,word in ipairs({"True","False","Undefined","Null","String","Number","Map","Array","Structure","Boolean",
            "authorized","notAuthorized","blocked","sleepMode","starting","yellowCard",
            "invalid_grant","invalid_client","access_denied","unauthorized","forbidden","rateLimitExceeded","ACCEPTED","SUCCESSFUL","INVALID","FAILED","PROCESSING","REJECTED"}) do
            if v==word then return v end
        end
        local prefix=v:match("^https?,https?://") or v:match("^https?://")
        return prefix and prefix.."…" or "<hidden>"
    end
    local function shape(v)
        if not v:match("^%s*[{%[]") then return end
        local ok,obj=pcall(A.json.decode,v)
        if not ok or type(obj)~="table" then return end
        if v:match("^%s*%[") then return #obj==0 and "array(empty)" or "array(nonempty)" end
        local fields={}
        for _,key in ipairs({"stateInstance","state","status","statusCode","code","error","errors",
            "message","date_intervals","receiptId","idMessage","data","result","url","args"}) do
            local value=obj[key]
            if value~=nil then
                local label=key
                if key=="stateInstance" or key=="state" or key=="status" or key=="statusCode" or key=="code" or key=="error" then
                    label=key.."="..safeValue(tostring(value))
                end
                fields[#fields+1]=label
            end
        end
        return "object("..table.concat(fields,",")..")"
    end
    local function message(line)
        local actual,expected=line:match("проверяемое значение %((.-)%) РАВНО %((.-)%)%.")
        if actual then
            local extra=""
            local scheme,rest=actual:match("^(https?,)(https?://.*)$")
            if scheme and rest==expected then
                extra=" (лишний префикс "..scheme..")"
            end
            return "[Failed] получено "..(shape(actual) or safeValue(actual))..", ожидалось "..safeValue(expected)..extra
        end
        local payload=line:match("^Сообщение:%s*([%[{].*)$")
        if payload then
            local summary=shape(payload)
            if summary then return summary end
        end
        local got,need=line:match("тип %- ([%w_]+)%) имеет тип %(([%w_]+)%)")
        if got then return "[Failed] тип "..safeValue(got)..", ожидался "..safeValue(need) end
        for _,literal in ipairs({"является ЗАПОЛНЕННЫМ","Value is not of object type","Index is out of range",
            "Object property is not found","Invalid type of argument","Не удалось получить файл!",
            "service account data is not valid JSON","данные service аккаунта не являются валидным JSON",
            "Connection refused","Connection timed out","certificate verify failed"}) do
            if line:find(literal,1,true) then return literal end
        end
        local status=line:match("HTTP/[%d%.]+ ([1-5]%d%d)%f[%D]") or line:match("HTTP ([1-5]%d%d)%f[%D]")
        if status then return "HTTP "..status end
        local n=line:match("Error in line: (%d+)")
        return n and ("Ошибка OneScript, строка "..n) or "Сообщение скрыто: неизвестный формат"
    end
    local function excerpt(trace,lib)
        local out,current,check={},nil,nil
        local exception,age
        local function flush()
            if not current then return end
            local c=current
            out[#out+1]=c.test.." | "..(c.atom or "метод неизвестен").." | "..(c.check or "нет проверки в стеке")
                .." | "..(c.msg or "нет сообщения")..(c.exception and " | "..c.exception or "")
            current=nil
        end
        local method,signal
        local green=lib=="GreenAPI" or lib=="GreenMax"
        for raw in trace:gmatch("[^\r\n]+") do
            local line=raw:gsub("\27%[[%d;]*[%a]",""):gsub("^%d%d%d%d%-%d%d%-%d%dT[%d:%.]+Z%s+%d%d%a%s+","")
            -- Match only fixed diagnostic literals. Never copy arbitrary response text.
            if green or lib=="Dropbox" then
                local name=line:match("^[%d%.%-/: ]+[AP]?M? |%s*([%w_\128-\255]+)%s*$")
                if name then
                    method,signal=name,nil
                elseif method and green then
                    if line:match('^%s*"instance is starting or not authorized"%s*$') then
                        signal="instance is starting or not authorized (запуск или отсутствие авторизации)"
                    elseif line:match('^%s*"stateInstance"%s*:%s*"notAuthorized"%s*,?%s*$') then
                        signal="stateInstance=notAuthorized"
                    end
                elseif method and lib=="Dropbox" and line:match('^%s*"%.tag"%s*:%s*"download_failed"%s*,?%s*$') then
                    signal="download_failed"
                end
            end
            -- OneScript can print an inner error just before the test runner
            -- reports a generic failure. Keep only a known module, line and type.
            if exception then
                age=age+1
                if age>8 then exception=nil end
            end
            local module,number=line:match("^%s*{Модуль .-OPI_([%w_]+)%.os / Error in line: (%d+) / Invalid type of argument}%s*$")
            if module==lib and #number<=7 then
                exception,age="OPI_"..lib..".os ("..number..") Invalid type of argument",0
            end
            local frame,num=line:match(" / Метод ([%w_\128-\255]+) / Строка (%d+)")
            if frame and #frame<=160 and (frame:find("Проверка_"..lib.."_",1,true)==1
                    or frame:find("Check_"..lib.."_",1,true)==1) then
                check=frame.." ("..num..")"
            end
            local test=line:match("^ОШИБКА: Тест: <([%w_\128-\255]+)>")
            if test then
                flush()
                if #out>=12 then break end
                current={test=A.clip(test,160),check=check,exception=exception}
                current.method,current.signal=method,signal
                method,signal=nil,nil
                exception=nil
                check=nil
            elseif current and not current.msg and line:find("Сообщение:",1,true)==1 then
                current.msg=message(line)
            elseif current and not current.atom then
                local name,n=line:match("^%s*%-> ([%w_\128-\255]+) %((%d+)%), ")
                if name and #name<=160 and name:find(lib.."_",1,true)==1
                    and line:find("OPIt",1,true) then
                    current.atom=name.." ("..n..")"
                    if current.signal and name==lib.."_"..current.method then
                        current.msg=(current.msg and current.msg.." | " or "")..current.signal
                    end
                end
            end
        end
        flush()
        return out
    end
    -- Only emit known phases, fixed error classes and a bounded source position.
    -- Cleanup output may contain unrelated errors and arbitrary checkout paths.
    local function buildExcerpt(trace)
        local phase,reason,position
        for line in trace:gmatch("[^\r\n]+") do
            if line:find("section_end:%d+:step_script") then break end
            if line:find("Release creating complete!",1,true) then phase="ReleaseFactory завершён"
            elseif line:find("Artifact: ",1,true) then phase="сбор артефактов"
            elseif line:find("wsl %-d ") then phase="WSL" end
            if line:find("cannot open ci/lib/json.lua: No such file or directory",1,true) then
                reason="не найден ci/lib/json.lua"
            elseif line:find("Intermediate result processing not found:",1,true) then
                reason="отсутствует нормализация промежуточного результата"
            elseif line:find("No such file or directory",1,true) then reason="файл не найден"
            elseif line:find("Permission denied",1,true) then reason="нет доступа"
            elseif line:find("No space left on device",1,true) then reason="недостаточно места" end
            local n=line:match("ci/lua/big%-floppa%.lua:(%d+):")
            if n and #n<=6 then position="ci/lua/big-floppa.lua:"..n end
        end
        local parts={}
        for _,v in ipairs({phase or false,reason or false,position or false}) do
            if v then parts[#parts+1]=v end
        end
        return #parts>0 and {table.concat(parts," | ")} or {}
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
                if diagnose and remaining>0 and (lib or builds[job.name]) and job.status=="failed" and (not next(wanted) or selected(job)) then
                    remaining=remaining-1
                    local ok,trace=pcall(G.api,"/jobs/"..job.id.."/trace","GET",nil,true,true)
                    local parsed,details=pcall(lib and excerpt or buildExcerpt,ok and type(trace)=="string" and trace or "",lib)
                    if not parsed then details={} end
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
        local lines={ref,p.status.." "..p.sha.." "..(type(p.ref)=="string" and p.ref or "")}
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
        local available,report=pcall(G.api,path.."/test_report","GET",nil,true)
        if not available then report=nil end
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
