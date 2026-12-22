-- Never copy trace fragments or API error bodies into GitLab notes.
return function(A,G)
    local M={limit=3}
    local project=A.env("CI_PROJECT_PATH")
    local function link(id)
        assert(tostring(id):match("^%d+$"))
        local text="GitLab job #"..id
        if not project:match("^[%w_./%-]+$") then return text end
        return "["..text.."](/"..project.."/-/jobs/"..id..")"
    end

    local function reason(path,agent,job)
        if not job or job.name~="Alpaca_"..agent.id then return "Статус задания недоступен." end
        if job.status=="canceled" then return "Задание отменено." end
        if job.status=="success" then return "Задание агента завершилось успешно. Проверь результат последующей проверки в обсуждении." end
        if job.status~="failed" then return "Нет итогового результата задания." end
        local failure=job.failure_reason
        if failure=="job_execution_timeout" or failure=="stuck_or_timeout_failure" then return "Истекло время выполнения задания." end
        if failure=="runner_system_failure" then return "Системная ошибка GitLab Runner.","runner" end
        local trace=G.api(path.."/trace","GET",nil,true,true) or ""
        local function has(text) return trace:find(text,1,true) end
        local file=trace:match("Issue branch has independent edits to (ci/[%w_./%-]+)")
        if file then return "Конфликт при публикации "..file..". В ветке задачи уже есть изменения. Используй рабочую копию ветки.","overlay" end
        if has("prepare-mcp failed") then
            if trace:match("Empty download: [^\r\n]+/mcp%-bsl%-context%-%d+%.%d+%.%d+%.jar") and has("curl: (28)") then
                return "До запуска модели истекло время загрузки JAR для BSL MCP.","bsl-download"
            end
            if has("Empty download:") then return "Не удалось скачать зависимость MCP до запуска модели.","download" end
            if has("MCP command not found") then return "На Runner не найдена команда MCP.","command" end
            if has("Missing T3 environment MCP") then return "В окружении T3 отсутствует требуемый MCP.","environment" end
            return "Сбой подготовки MCP до запуска модели.","prepare-mcp"
        end
        if has("Missing required MCP decision") then return "Модель завершила работу без обязательного решения MCP." end
        if has("no model available during quota cooldown") then return "Нет доступных моделей из-за лимитов провайдеров." end
        if has("run-t3: no enabled provider") then return "Нет включённого провайдера T3.","provider" end
        if has("Cannot prepare local tests") then return "Не удалось подготовить данные для локальных тестов.","test-data" end
        if has("T3 failed") then return "Сбой сессии T3. Подробности в журнале задания." end
        if has("Cannot commit agent changes") then return "Не удалось сохранить изменения агента в Git." end
        if has("comment-pr failed") then return "Не удалось опубликовать комментарий." end
        return "Задание завершилось ошибкой. Причину по журналу определить не удалось."
    end

    local function summary(row,agent)
        -- Also read notes created before job links were introduced.
        local id=row.body:match("GitLab job #(%d+)")
        if not id then return "Номер задания отсутствует." end
        local path="/jobs/"..id
        local ok,text,category,pipeline=pcall(function()
            local job=G.api(path,"GET",nil,true)
            local message,code=reason(path,agent,job)
            local pid=code and type(job.pipeline)=="table" and tostring(job.pipeline.id)
            return message,code,pid and pid:match("^%d+$")
        end)
        local ref=link(id)..(pipeline and " · pipeline #"..pipeline or "")
        return ref.." · "..(ok and text or "Не удалось получить диагностику из GitLab."),category,id
    end

    -- Only one automated handoff per agent until the owner starts a new chain.
    -- A posted stop note also survives a failed acknowledgement of the directive.
    function M.history(stamps,agent,directive)
        local previous,escalated={},false
        for _,s in ipairs(stamps) do
            if A.ieq(s.login,"bayselonarrend") and A.mentions_agent(s.body) then escalated=false end
            if s.nativeIssue and s.internal and s.login==agent.login then
                local stopped,target=s.body:match("^<!%-%- alpaca%-stop: ([ime]%d+_%d+) (%w+) %-%->")
                if stopped==directive then return previous,escalated,true end
                if target=="nikita" then escalated=true end
                if s.body:find("<!-- alpaca-attempt: "..directive.." -->",1,true)==1 then
                    previous[#previous+1]=s
                end
            end
        end
        return previous,escalated,false
    end

    -- Inspect failure messages only. Tests also print expected HTTP error responses.
    local function gateway(job)
        local suite,lang=job.name:match("^(%a+)_(%a+)_[%w_]+$")
        if (suite~="os" and suite~="server") or (lang~="ru" and lang~="en") then return end
        local ok,trace=pcall(G.api,"/jobs/"..job.id.."/trace","GET",nil,true,true)
        if not ok or type(trace)~="string" then return end
        for line in trace:gmatch("[^\r\n]+") do
            line=line:gsub("^%S+ %d%d[OE] ","")
            if line:match("^Сообщение:") or line:match("^Message:") then
                local code=line:match("Сервер вернул статус (50[234])%f[%D]")
                    or line:match("The server returned the status (50[234])%f[%D]")
                    or line:match("HTTP/%d[.%d]* (50[234])%f[%D]")
                    or line:match("HTTP (50[234])%f[%D]")
                if code then
                    return link(job.id).." · "..job.name.." · HTTP "..code..". Проверь шлюз и доступность сервиса."
                end
            end
        end
    end

    -- Classify the verification infrastructure separately from test assertions.
    -- SaveTestData may be a secondary failure after Prepare, regardless of job order.
    function M.verification(jobs)
        local fallback
        for _,job in ipairs(jobs) do
            if job.status=="failed" then
                if job.failure_reason=="runner_system_failure" then
                    fallback=fallback or link(job.id).." · Системная ошибка GitLab Runner."
                elseif job.name=="Prepare" or job.name=="PrepareTests" or job.name=="SaveTestData" then
                    local ok,trace=pcall(G.api,"/jobs/"..job.id.."/trace","GET",nil,true,true)
                    if ok and type(trace)=="string" then
                        if job.name=="SaveTestData" then
                            if trace:find("Test workspace belongs to another pipeline",1,true) then
                                fallback=fallback or link(job.id).." · SaveTestData получил рабочий каталог другого пайплайна."
                            end
                        elseif trace:match("big%-floppa%.lua:%d+: Invalid mode") then
                            return link(job.id).." · "..job.name.." отклонил OPI_MODE (Invalid mode). Проверь передачу переменных в дочерний пайплайн."
                        elseif trace:match("big%-floppa%.lua:%d+: Expected protected BigFloppa job") then
                            return link(job.id).." · Не выполнены условия защищённого запуска BigFloppa."
                        end
                    end
                end
            end
        end
        if fallback then return fallback end
        for _,job in ipairs(jobs) do
            if job.status=="failed" then
                local diagnostic=gateway(job)
                if diagnostic then return diagnostic end
            end
        end
    end

    function M.message(agent,marker,previous,hops,escalated)
        local n=#previous
        local details,classes,ids={},{},{}
        for i=math.max(1,n-M.limit+1),n do
            details[i],classes[i],ids[i]=summary(previous[i],agent)
        end
        local repeated=n>=2 and classes[n] and classes[n]==classes[n-1] and ids[n]~=ids[n-1]
        if n>=M.limit or hops or repeated then
            local send=repeated and not hops and not escalated and agent.id~="nikita"
            local directive=assert(marker:match("alpaca%-attempt: ([ime]%d+_%d+)"))
            local lines={"<!-- alpaca-stop: "..directive..(send and " nikita" or " owner").." -->","<!-- alpaca -->",
                hops and "Достигнут предел 16 запусков по обращениям агентов."
                or repeated and "Два запуска подряд завершились одинаковой инфраструктурной ошибкой. Повторы остановлены."
                or "Исчерпаны все "..M.limit.." попытки выполнить поручение."}
            for i=math.max(1,n-M.limit+1),n do lines[#lines+1]=i..". "..details[i] end
            if send then
                lines[#lines+1]="\n@NikitaTheAlpaca, проверь причину сбоя запуска "..agent.login
                    ..". После проверки исправления вызови меня один раз для продолжения исходного поручения. Если нужна помощь владельца, используй wait_for_human."
            else
                lines[#lines+1]="\n@bayselonarrend, проверь причину остановки."
            end
            return table.concat(lines,"\n"),true
        end
        local text=marker.."\n"..agent.login.." · "..link(A.env("CI_JOB_ID")).." · попытка "..(n+1).." из "..M.limit
        if n>0 then text=text.."\n\nПредыдущая попытка · "..details[n] end
        return text,false
    end
    return M
end
