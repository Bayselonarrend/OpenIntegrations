-- Only validated decisions, never issue text, become CI parameters.
return function(A)
    local M={}
    local C=dofile(A.lib.."/changes.lua")(A)
    local function output(name) return A.trim(A.read(A.out.."/"..name..".txt") or "") end
    function M.request(mode,changed,comment)
        local selected=output("test-job")
        assert(selected=="" or C.valid_job(selected),"Invalid test selection")
        local context=output("verification")
        local review=mode=="confirm" and (comment or ""):lower():find("@ruslanthealpaca",1,true)
        local server=output("yaxunit")=="server" or context:match("^server")
        if not (changed or output("run-tests")=="yes" or output("yaxunit")=="server"
            or (selected~="" and selected~="none") or review or context:match("^server retest")) then return "none" end
        if selected=="" or selected=="none" then selected=C.pick(C.read(),true) or C.full end
        local lib=selected:match("/OpiSplitTests/([%w_]+)/") or "all"
        return (server and "1c " or "os ")..lib
    end
    function M.ack(id)
        local T=dofile(A.lib.."/targets.lua")(A)
        if id:match("^e%d+_%d+$") then return T.eyes(id) end
        local ok,err=pcall(T.eyes,id)
        if not ok then
            local kind,iid,note=id:match("^([im])(%d+)_(%d+)$")
            local G=dofile(A.lib.."/gitlab.lua")(A)
            for _,v in ipairs(G.list(G.path(kind=="m",iid).."/notes/"..note.."/award_emoji")) do
                if v.name=="eyes" and v.user.username==A.agent(A.env("ALPACA_AGENT")).login then return end
            end
            error(err)
        end
    end
    function M.diagnosticChecked(pr,head,mode)
        local G=dofile(A.lib.."/gitlab.lua")(A)
        local verified=false
        for _,note in ipairs(G.notes(false,A.issue())) do
            if note.internal and note.author.login=="PolinaTheAlpaca"
                and note.body:find("<!-- alpaca-diagnostics: "..head.." -->",1,true) then verified=true end
        end
        if not verified or mode~="analyze" then return verified end
        for _,note in ipairs(G.notes(true,pr)) do
            if note.author.login=="RuslanTheAlpaca" and note.body:find("<!-- alpaca-approval: "..head.." -->",1,true) then return true end
        end
        return false
    end
    function M.checked(pr,head)
        local G=dofile(A.lib.."/gitlab.lua")(A)
        local rows=assert(C.read(),"Cannot establish merge base")
        local required=false
        for _,r in ipairs(rows) do
            if r.path:match("^src/") or r.path=="data.sqlite.gpg" or r.path:match("^service/yaxunit_conf/") then required=true end
        end
        if not required then return true end
        for _,note in ipairs(G.notes(true,pr)) do
            local sha,pid=note.body:match("<!%-%- alpaca%-verified: (%x+) (%d+) %-%->")
            if sha==head and note.author.login=="PolinaTheAlpaca" and G.api("/pipelines/"..pid).status=="success" then
                return true
            end
        end
        return false
    end
    return M
end
