-- The issue authorizes one concrete manual job, never a whole release.
return function(A,G)
    local policy=dofile(A.lib.."/release-policy.lua")(A)
    local M={}
    local function context(state,id,asked)
        return {phase="approval",version=state.version,approvalPipeline=id,
            askedAt=asked,waitFor="bayselonarrend",replyTo="KseniaTheAlpaca"}
    end
    local function reply(state,step,id)
        local gate=state.gitlab.approval
        if not gate or gate.id~=id or gate.step~=step.id then return nil end
        return policy.reply(context(state,id,gate.at),step,G.notes(false,state.issue))
    end
    function M.ready(state,step)
        local ci=state.gitlab
        if not ci or not ci.automatic then return false end
        if not step or ci.step~=step.id then return true end
        for _,id in pairs(ci.runs or {}) do
            local p=G.api("/pipelines/"..assert(tonumber(id)))
            if p.status=="manual" then return reply(state,step,id)~=false end
            if p.status~="success" and p.status~="failed" and p.status~="canceled" then return false end
        end
        return true
    end
    function M.confirm(state,step,p,input,save)
        local id=assert(tonumber(p.id))
        local ci=state.gitlab
        assert(ci.step==step.id and ci.runs.job1==id and (input.upload_artifacts or input.mode=="publish"))
        assert(p.ref=="main" and p.source=="api" and p.user.id==3 and p.name==input.mode,
            "Expected a Ksenia release pipeline on main")
        local path="/pipelines/"..id
        local decision=reply(state,step,id)
        if decision==nil then
            local request=context(state,id)
            local text="<!-- alpaca -->\n\n@bayselonarrend, "..step.title..". [Пайплайн #"..id.."]("..p.web_url.."), коммит `"..p.sha.."`.\n\nПодтвердить отдельным комментарием\n\n`"
                ..policy.command(request,step,"approve").."`\n\nОстановить\n\n`"..policy.command(request,step,"stop").."`"
            local note=G.comment(false,state.issue,text)
            ci.approval={id=id,step=step.id,at=assert(note.created_at)}
            save()
        elseif decision=="stop" then
            G.api(path.."/cancel","POST")
            return "stop"
        elseif decision then
            for _,job in ipairs(G.list(path.."/jobs")) do
                if job.name=="ConfirmRelease" and job.status=="manual" and job.pipeline.id==id then
                    G.api("/jobs/"..assert(tonumber(job.id)).."/play","POST")
                    return "played"
                end
            end
            error("Missing manual confirmation job")
        end
        return "waiting"
    end
    return M
end
