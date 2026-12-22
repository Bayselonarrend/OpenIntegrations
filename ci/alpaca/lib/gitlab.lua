-- GitLab REST. The API endpoint is trusted configuration, never an issue or MR field.
return function(A,envProject)
    local mentions=envProject=="mentions"
    local watch=envProject=="watch" or mentions
    if mentions and A.env("OPI_MODE")=="agent" then
        assert(A.env("CI_ENVIRONMENT_NAME")=="alpaca-"..A.env("ALPACA_AGENT"))
    elseif watch then
        assert(A.env("CI_ENVIRONMENT_NAME")=="alpaca-watch")
    elseif envProject then
        local agent=A.env("ALPACA_AGENT")
        local check=A.env("OPI_MODE")=="agent-check"
        assert(agent=="nikita" or agent=="ruslan" or agent=="ksenia" or check)
        assert(A.env("CI_ENVIRONMENT_NAME")==(check and "alpaca-watch" or "alpaca-"..agent))
    elseif A.gitlab then return A.gitlab end
    local G = {}
    if not envProject then A.gitlab = G end
    local host = not A.windows and os.getenv("OPI_CONTROL_DOCKER")=="1" and "gitlab" or "127.0.0.1"
    local root = "http://"..host..":8929/api/v4/projects/"..(envProject and "main%2Fopenintegrations-env" or "1")
    local ids = {bayselonarrend=1, kseniathealpaca=3, nikitathealpaca=4,
        polinathealpaca=5, ruslanthealpaca=6, vitalythealpaca=7}

    function G.trusted(user, body)
        return user and type(user.username)=="string" and user.id~=nil
            and ids[user.username:lower()]==user.id
            and not tostring(body):find("<!-- opi-sync:",1,true)
    end

    function G.api(path, method, payload, allow404, asText)
        local check=A.env("OPI_MODE")=="agent-check"
        if mentions then
            local endpoint=path:match("^([^?]+)")
            assert(not method and not payload and (endpoint=="/merge_requests"
                or endpoint:match("^/merge_requests/%d+/notes$")))
        elseif watch then assert(not method and not payload and path:match("^/merge_requests/%d+$")) end
        if envProject and check then assert(not method and not payload) end
        local key=(watch or (envProject and check)) and "CI_JOB_TOKEN" or "ALPACA_GITLAB_TOKEN"
        local token = os.getenv(key) or ""
        assert(token~="" and not token:find("[\r\n]"),"Missing "..key)
        assert(path:match("^/[%w_/%-%.%?&=]+$"),"Invalid GitLab path")
        local out,header,request=A.temp("gl"),A.temp("headers"),A.temp("request")
        local args={"curl","-sS","--noproxy","*","--max-time","60","-H","@-","-D",header,"-o",out,"-X",method or "GET"}
        if payload then
            A.write(request,A.json.encode(payload))
            for _,v in ipairs({"-H","Content-Type: application/json","--data-binary","@"..request}) do args[#args+1]=v end
        end
        args[#args+1]=root..path
        local cmd=A.argv(args)
        local pipe=assert(io.popen(A.windows and ('"'..cmd..'"') or cmd,"w"))
        pipe:write(((watch or (envProject and check)) and "JOB-TOKEN: " or "PRIVATE-TOKEN: ")..token.."\n")
        pipe:close()
        local raw,headers=A.read(out) or "",A.read(header) or ""
        os.remove(out);os.remove(header);os.remove(request)
        local status=0
        for s in headers:gmatch("HTTP/%S+%s+(%d%d%d)") do status=tonumber(s) end
        if allow404 and status==404 then return nil end
        assert(status>=200 and status<300,"GitLab "..(method or "GET").." "..path.." HTTP "..status)
        if asText then return raw end
        if raw~="" then
            if envProject then return A.json.decode(raw) end
            return A.decode(raw,"GitLab "..path)
        end
    end
    function G.list(path)
        local all={}
        for page=1,1000 do
            local rows=G.api(path..(path:find("?",1,true) and "&" or "?").."per_page=100&page="..page)
            for _,v in ipairs(rows) do all[#all+1]=v end
            if #rows<100 then return all end
        end
        error("GitLab pagination limit")
    end
    function G.path(mr,id)
        assert(tostring(id):match("^%d+$"),"Invalid GitLab IID")
        return (mr and "/merge_requests/" or "/issues/")..id
    end
    local function author(u,text)
        return {login=G.trusted(u,text) and u.username or "external",databaseId=u.id}
    end
    local function view(v)
        return {number=v.iid,confidential=v.confidential==true,title=v.title,body=type(v.description)=="string" and v.description or "",author=author(v.author,v.description),
            state=v.state=="opened" and "OPEN" or v.state:upper(),isDraft=v.draft==true,
            headRefName=v.source_branch,baseRefName=v.target_branch,headRefOid=v.sha,
            mergeCommit={oid=type(v.merge_commit_sha)=="string" and v.merge_commit_sha or nil},url=v.web_url}
    end
    function G.open(mr)
        local path=mr and "/merge_requests" or "/issues"
        local list={}
        for _,v in ipairs(G.list(path.."?scope=all&state=opened&order_by=updated_at&sort=desc")) do
            if not mr or v.source_project_id==v.target_project_id then list[#list+1]=view(v) end
        end
        return list
    end
    function G.notes(mr,id)
        local list={}
        for _,v in ipairs(G.list(G.path(mr,id).."/notes?sort=asc&order_by=created_at")) do
            if not v.system then
                v.createdAt=v.created_at
                v.user=v.author
                v.author=author(v.user,v.body)
                list[#list+1]=v
            end
        end
        return list
    end
    function G.view(mr,id,comments)
        local path=G.path(mr,id)
        local result=view(G.api(path))
        if comments then
            result.comments=G.notes(mr,id)
            result.reviews={}
            if mr then
                local approved={}
                for _,item in ipairs(G.api(path.."/approvals").approved_by or {}) do approved[item.user.id]=true end
                for _,note in ipairs(result.comments) do
                    local sha=note.body:match("<!%-%- alpaca%-approval: (%x+) %-%->")
                    if sha and sha==result.headRefOid and approved[note.user.id] then
                        result.reviews[#result.reviews+1]={state="APPROVED",author=note.author,body=note.body,submittedAt=note.createdAt}
                    end
                end
            end
        end
        return result
    end
    function G.create(head,title,body,reviewers)
        local data={source_branch=head,target_branch="main",title="Draft: "..title,description=body}
        if reviewers and #reviewers>0 then
            -- GitLab Free supports a single assigned reviewer.
            data.reviewer_ids={(assert(ids[reviewers[1]:lower()],"Unknown reviewer"))}
        end
        return G.api("/merge_requests","POST",data).iid
    end
    function G.ready(id)
        local view=G.view(true,id)
        if view.isDraft then
            local title=view.title:gsub("^[Dd][Rr][Aa][Ff][Tt]:%s*","")
            assert(not G.api(G.path(true,id),"PUT",{title=title}).draft,"MR is still a draft")
        end
    end
    function G.comment(mr,id,body,internal)
        -- Text generated by the agent must not execute GitLab quick actions.
        body=("\n"..body):gsub("\n([ \t]*)/","\n%1&#47;"):sub(2)
        local data={body=body}
        if internal then data.internal=true end
        return G.api(G.path(mr,id).."/notes","POST",data)
    end
    return G
end
