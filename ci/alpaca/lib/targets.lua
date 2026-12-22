-- GitLab issues and MRs have independent IID namespaces. Only notes are commands.
return function(A,env)
    local G=dofile(A.lib.."/gitlab.lua")(A)
    local T={}
    local cutoff="2026-12-18T12:10:00Z"
    local function command(note,mr)
        local user,body=note.user,note.body
        if note.system or type(body)~="string" or body=="" or A.timekey(note.created_at)<cutoff then return end
        if G.trusted(user,body) then return user.username,body end
        if mr or not user or note.created_at~=note.updated_at then return end

        -- OpiSync maps GitHub IDs to distinct GitLab actors. Never trust the
        -- displayed name alone, or grant the sync account native owner rights.
        local header,text,nonce=body:gsub("\r\n","\n"):match("^([^\n]+)\n\n(.-)\n\n<!%-%- opi%-sync:(%x+) %-%->$")
        if not nonce or #nonce~=32 or text=="" then return end
        local name,at=header:lower():match("^%[github%]%(https://github%.com/bayselonarrend/openintegrations/issues/%d+#issuecomment%-%d+%) · %*%*([%w_%-]+)%*%* · (%d%d%d%d%-%d%d%-%d%dt%d%d:%d%d:%d%dz)$")
        if not name then
            name,at=header:lower():match("^sourcecraft · %*%*([%w_%-]+)%*%* · (%d%d%d%d%-%d%d%-%d%dt%d%d:%d%d:%d%d%.?%d*z)$")
            if not name or not G.trusted(user,text) or user.username:lower()~=name then return end
        end
        if A.timekey(at:upper())<cutoff then return end
        if name=="bayselonarrend" and ((user.id==10 and user.username=="OpiSync")
            or (user.id==1 and user.username:lower()==name)) then
            return name,text,true
        end
        if user.id~=1 and G.trusted(user,text) and user.username:lower()==name then
            return user.username,text,true
        end
    end

    local mode=A.env("OPI_MODE")
    if not env and (mode=="watch" or mode=="agents" or mode=="agent") then
        env=dofile(A.lib.."/gitlab.lua")(A,"mentions")
    end
    local byIssue
    local function env_mr(issue)
        if not env then return end
        if not byIssue then
            byIssue={}
            for _,mr in ipairs(env.open(true)) do
                local key=mr.headRefName:match("^alpaca/(%d+)$")
                if key and mr.baseRefName=="main" then byIssue[key]=mr.number end
            end
        end
        return byIssue[tostring(issue)]
    end
    local function add(bag,acks,client,prefix,iid)
        local mr=prefix~="i"
        for _,note in ipairs(client.notes(mr,iid)) do
            local login,body,imported=command(note,mr)
            local ack=login and not mr and not imported and note.internal
                and body:match("^<!%-%- alpaca%-env%-ack: (e%d+_%d+) %-%->$")
            if ack then
                -- CI_JOB_TOKEN can read MR notes, but cannot list emoji reactions.
                acks[ack]=acks[ack] or {}
                table.insert(acks[ack],login)
            elseif login then
                local id=prefix..iid.."_"..note.id
                local kind="human"
                if body:find("<!-- alpaca-start -->",1,true) then kind="start"
                elseif body:find("<!-- alpaca -->",1,true) then kind="job" end
                local eyes=acks[id] or {}
                if prefix~="e" and A.mentions_agent(body) then
                    for _,award in ipairs(G.list(G.path(mr,iid).."/notes/"..note.id.."/award_emoji")) do
                        if award.name=="eyes" then eyes[#eyes+1]=award.user.username end
                    end
                end
                bag[#bag+1]={login=login,ownerId=note.user.id,at=note.created_at,internal=note.internal==true,
                    nativeIssue=not imported and not mr,
                    unedited=not imported and not mr and note.created_at==note.updated_at,kind=kind,body=body,eyes=eyes,
                    id=id}
            end
        end
    end
    function T.stamps(issue,mr)
        local bag,acks={},{}
        add(bag,acks,G,"i",issue)
        if tonumber(mr) and tonumber(mr)>0 then add(bag,acks,G,"m",mr) end
        local iid=env_mr(issue)
        if iid then add(bag,acks,env,"e",iid) end
        table.sort(bag,function(a,b)return a.at<b.at or (a.at==b.at and a.id<b.id) end)
        dofile(A.lib.."/human.lua")(A).annotate(bag)
        return bag
    end
    T.tail=T.stamps
    function T.eyes(id)
        if id:match("^e%d+_%d+$") then
            local marker="<!-- alpaca-env-ack: "..id.." -->"
            local login=A.agent(A.env("ALPACA_AGENT")).login
            for _,note in ipairs(G.notes(false,A.issue())) do
                if note.internal and note.author.login==login and note.body==marker then return end
            end
            assert(G.comment(false,A.issue(),marker,true).internal,"Missing internal Env acknowledgement")
            return
        end
        local kind,iid,note=id:match("^([im])(%d+)_(%d+)$")
        assert(kind,"Invalid note ID")
        G.api(G.path(kind=="m",iid).."/notes/"..note.."/award_emoji","POST",{name="eyes"})
    end
    return T
end
