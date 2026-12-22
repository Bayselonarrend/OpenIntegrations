-- Only native GitLab issue notes control the pause. The label is for display.
return function(A)
    local H={}
    local marker="<!-- alpaca-waiting-for-human -->"
    local label="waiting-for-human"

    -- A completed task is an owner notification, never a resume request.
    function H.ready(G,issue,key,detail)
        assert(key:match("^[%w_%-]+$"))
        local tag="<!-- alpaca-ready: "..key.." -->"
        for _,note in ipairs(G.notes(false,issue)) do
            if note.internal and note.author.login==A.agent(A.env("ALPACA_AGENT")).login
                and note.body:find(tag,1,true) then return end
        end
        local body="<!-- alpaca -->\n\n@bayselonarrend, задача #"..issue.." готова к твоей проверке. "..detail
        local note=G.comment(false,issue,tag.."\n"..A.stamp_job(body),true)
        assert(note.internal and note.body:find(tag,1,true),"Missing owner notification")
    end

    function H.annotate(stamps)
        local waiting,ready,published
        for _,s in ipairs(stamps) do
            local internal=s.nativeIssue and s.internal and s.ownerId~=1 and A.trusted(s.login)
            if internal and s.login=="NikitaTheAlpaca" and s.body:match("^<!%-%- alpaca%-job: Alpaca/Nikita/AlpacaPipelines ")
                and s.body:match("<!%-%- alpaca%-say: i%d+_%d+ internal %d+.-%-%->$") then
                local id=s.body:match("Изменения стенда отправлены в %[Env !%d+%]%(/main/openintegrations%-env/%-/merge_requests/(%d+)%)")
                if id then published=id end
            end
            if internal and (s.body:match("^<!%-%- alpaca%-ready: [%w_%-]+ %-%->")
                or s.body:find("<!-- alpaca-stand-review -->",1,true)) then
                s.resumeBoundary=true
                waiting,ready=nil,nil
            elseif internal and (s.body:sub(1,#marker)==marker or s.body:match("^<!%-%- alpaca%-stop: [ime]%d+_%d+ owner %-%->\r?\n<!%-%- alpaca%-waiting%-for%-human %-%->")) then
                waiting,ready=s,nil
            elseif waiting and internal
                and s.body:match("^<!%-%- alpaca%-attempt: i%d+_%d+ %-%->\r?\n<!%-%- alpaca%-resume: (i%d+_%d+) %-%->")==waiting.id then
                -- GitLab changes updated_at when the worker acknowledges the
                -- owner's note with eyes. Persist acceptance in the claim.
                -- A deployment release is itself the next directive. Never
                -- replay the owner's confirmation if the eyes request failed.
                s.resumeBoundary=waiting.deployment and true or ready or true
                waiting,ready=nil,nil
            elseif waiting and s.unedited and s.ownerId==1 and A.ieq(s.login,"bayselonarrend")
                and s.at>waiting.at then
                local confirm=A.trim(s.body):lower()=="@"..waiting.login:lower().." готово"
                if confirm or A.mentions_agent(s.body) then
                    ready=s
                    s.resume=waiting.id
                    -- Only the pause author's "готово" confirms stand deployment.
                    if confirm then s.deployment=waiting.deployment end
                end
            end
            if waiting==s and s.login=="NikitaTheAlpaca" then
                local mr,target=s.body:match("^<!%-%- alpaca%-waiting%-for%-human %-%->\r?\n<!%-%- alpaca%-env: (%d+) (%a+) %-%->")
                if target=="polina" or target=="vitaly" then
                    s.deployment={mr=mr,target=target,manual=s.body:find("<!-- alpaca-manual -->",1,true)~=nil}
                elseif published and s.body:match("http://127%.0%.0%.1:8929/main/openintegrations%-env/%-/merge_requests/"..published.."%f[%D]") then
                    -- Older test failures had a separate publication note and explicit MR link.
                    s.deployment={mr=published,target="polina"}
                end
            end
            if s==waiting or s.resumeBoundary then published=nil end
        end
        stamps.waiting,stamps.ready=waiting,ready
    end

    function H.label(G,issue,paused)
        local field=paused and "add_labels" or "remove_labels"
        local ok=pcall(G.api,G.path(false,issue),"PUT",{[field]=label})
        if not ok then print("Cannot update waiting-for-human label; issue notes remain authoritative") end
    end

    function H.stop(G,issue,agent,body)
        local header,details=body:match("^(<!%-%- alpaca%-stop: [ime]%d+_%d+ owner %-%->)\n(.*)$")
        if not header then return G.comment(false,issue,body,true) end
        local note=G.comment(false,issue,header.."\n"..marker.."\n"..details
            .."\n\nЕсли действие выполнено, напиши `@"..agent.login.." готово`. Если не согласен или исправление на стороне агента, упомяни нужного агента и напиши, что сделать.",true)
        assert(note.internal and note.body:find(marker,1,true),"Missing internal pause note")
        H.label(G,issue,true)
    end

    function H.pause(G,issue,agent,text,metadata,auto)
        assert(text~="" and #text<=2000 and not text:find("@",1,true))
        local body=marker.."\n"..(metadata or "").."<!-- alpaca -->\n\n@bayselonarrend, требуется твоё участие.\n\n"..text
            ..(auto and "\n\nТолько если применишь изменения вручную, напиши `@"..agent.login.." готово`."
                or "\n\nЕсли действие выполнено, напиши `@"..agent.login.." готово`.")
            .." Если не согласен или исправление на стороне агента, упомяни нужного агента и напиши, что сделать."
        local note=G.comment(false,issue,body,true)
        assert(note.internal==true and note.body:sub(1,#marker)==marker,"Missing internal pause note")
        H.label(G,issue,true)
    end

    function H.deploy(G,issue,agent,mr,target,reason,manual)
        assert(agent.id=="nikita" and mr:match("^%d+$"))
        local instruction="Проверь [Env !"..mr.."](/main/openintegrations-env/-/merge_requests/"..mr.."). Подтверди готовность только после слияния и применения изменений на стенде."
        local metadata
        if target then
            assert(target=="vitaly" or target=="polina")
            metadata="<!-- alpaca-env: "..mr.." "..target.." -->\n"
            if manual then
                metadata=metadata.."<!-- alpaca-manual -->\n"
            else
                instruction="[Env !"..mr.."](/main/openintegrations-env/-/merge_requests/"..mr..") готов к слиянию. Слей его. После слияния Никита попробует применить конфигурацию edge и проверит доступность сервисов."
            end
            instruction=instruction.." Затем оркестратор вызовет "..A.agent(target).login.." для повторной проверки."
        end
        H.pause(G,issue,agent,(reason or "")..instruction,metadata,target and not manual)
    end

    function H.ownerMerge(mr,issue)
        local user=mr.merge_user or mr.merged_by
        return mr.state=="merged" and mr.target_branch=="main" and mr.source_branch=="alpaca/"..issue
            and type(user)=="table" and user.id==1 and A.ieq(user.username,"bayselonarrend")
            and mr.source_project_id==mr.target_project_id and type(mr.merged_at)=="string"
    end

    function H.release(G,env,issue,agent,stamp,claim)
        local pending=stamp.deployment
        local mr=env.api("/merge_requests/"..pending.mr)
        if not H.ownerMerge(mr,issue) or A.timekey(mr.merged_at)>=A.timekey(stamp.at) then
            return H.deploy(G,issue,agent,pending.mr,pending.target,"GitLab не подтвердил, что ты слил ветку задачи в main до ответа. ",pending.manual)
        end
        H.handoff(G,issue,pending,claim,"владелец подтвердил применение")
    end

    function H.handoff(G,issue,pending,claim,result)
        local peer=A.agent(pending.target)
        local body=claim.."\n<!-- alpaca -->\n\n@"..peer.login..", "..result.." Env !"..pending.mr..
            " на стенде. Выполни отложенную проверку по моему отчёту перед паузой в этой задаче. Сверь результат с исходным падением."
        local note=G.comment(false,issue,body,true)
        assert(note.internal and A.mentioned(peer,note.body),"Missing deployment handoff")
        H.label(G,issue,false)
    end
    return H
end
