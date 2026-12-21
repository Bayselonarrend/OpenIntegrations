-- A protected maintenance job re-reads both projects. No model or shell input from notes.
return function(A)
    local D={}
    local H=dofile(A.lib.."/human.lua")(A)

    function D.pending(stamps)
        local w=stamps.waiting
        if not w or not w.deployment or w.deployment.manual or stamps.ready or not w.unedited
            or A.eyes(w,"NikitaTheAlpaca") then return false end
        for _,s in ipairs(stamps) do
            if s.nativeIssue and s.ownerId==1 and s.at>w.at then return false end
        end
        return true
    end

    function D.trigger(stamps,read)
        if not D.pending(stamps) then return end
        local w=stamps.waiting
        local ok,mr=pcall(read,"/merge_requests/"..w.deployment.mr)
        if not ok or not mr then
            print("Cannot read Env MR !"..w.deployment.mr)
            -- Let Nikita verify permanent access failures and notify the owner once.
            if tostring(mr):match("HTTP 40[134]$") then return w.id end
        elseif mr.state=="merged" or mr.state=="closed" then
            return w.id
        end
    end

    function D.apply(env,issue,w,edge)
        local mr=env.api("/merge_requests/"..w.deployment.mr)
        if mr.state=="opened" then
            error({reason="MR ещё открыт, AlpacaWatch не подтвердил его состояние. Проверь доступ CI_JOB_TOKEN к Env"},0)
        end
        if not H.ownerMerge(mr,issue) or type(mr.source_project_id)~="number"
            or A.timekey(mr.merged_at)<=A.timekey(w.at) then
            error({reason="Нет подтверждения слияния владельцем после паузы"},0)
        end
        local sha=mr.merge_commit_sha
        if type(sha)~="string" or #sha~=40 or not sha:match("^%x+$") then
            error({reason="Нет SHA слияния"},0)
        end
        edge(sha)
        return sha
    end

    function D.execute()
        local G=dofile(A.lib.."/gitlab.lua")(A)
        local T=dofile(A.lib.."/targets.lua")(A)
        local issue,id=A.issue(),A.env("COMMENT")
        local stamps=T.stamps(tonumber(issue),0)
        local w=stamps.waiting
        if not w or w.id~=id or not w.deployment then
            for _,s in ipairs(stamps) do
                if s.id==id and s.deployment and s.ownerId==4 then return true end
            end
            return false
        end
        if not D.pending(stamps) or G.view(false,issue).state~="OPEN" then return true end
        local agent=A.agent("nikita")
        local env=dofile(A.lib.."/gitlab.lua")(A,true)
        local edge=dofile(A.lib.."/edge.lua")(A)
        -- Serialized by opi-windows-stand. Persist the claim before any local change.
        T.eyes(id)
        local ok,result=pcall(D.apply,env,issue,w,edge)
        local pending=w.deployment
        if not ok then
            local reason=type(result)=="table" and result.reason or "Ошибка задания обслуживания, проверь журнал GitLab"
            H.deploy(G,issue,agent,pending.mr,pending.target,reason..". Автоповтора не будет. ",true)
            error("Env maintenance failed")
        end
        local latest=T.stamps(tonumber(issue),0)
        if latest.waiting and latest.waiting.id==id and not latest.ready then
            local claim="<!-- alpaca-attempt: "..id.." -->\n<!-- alpaca-resume: "..id.." -->"
            H.handoff(G,issue,pending,claim,"nginx перезагружен, проверки HTTP и S3 прошли после применения "..result:sub(1,8).." из")
        end
        return true
    end
    return D
end
