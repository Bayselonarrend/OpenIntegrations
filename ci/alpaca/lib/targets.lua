-- GitLab issues and MRs have independent IID namespaces. Only notes are commands.
return function(A)
    local G=dofile(A.lib.."/gitlab.lua")(A)
    local T={}
    local function add(bag,mr,iid)
        for _,note in ipairs(G.notes(mr,iid)) do
            local body=note.body
            if G.trusted(note.user,body) and A.timekey(note.created_at) >= "2026-12-18T12:10:00Z"
                and not note.system and body~="" then
                local kind="human"
                if body:find("<!-- alpaca-start -->",1,true) then kind="start"
                elseif body:find("<!-- alpaca -->",1,true) then kind="job" end
                local eyes={}
                if A.mentions_agent(body) then
                    for _,award in ipairs(G.list(G.path(mr,iid).."/notes/"..note.id.."/award_emoji")) do
                        if award.name=="eyes" then eyes[#eyes+1]=award.user.username end
                    end
                end
                bag[#bag+1]={login=note.user.username,ownerId=note.user.id,at=note.created_at,
                    unedited=not mr and note.created_at==note.updated_at,kind=kind,body=body,eyes=eyes,
                    id=(mr and "m" or "i")..iid.."_"..note.id}
            end
        end
    end
    function T.stamps(issue,mr)
        local bag={}
        add(bag,false,issue)
        if tonumber(mr) and tonumber(mr)>0 then add(bag,true,mr) end
        table.sort(bag,function(a,b)return a.at<b.at end)
        return bag
    end
    T.tail=T.stamps
    function T.eyes(id)
        local kind,iid,note=id:match("^([im])(%d+)_(%d+)$")
        assert(kind,"Invalid note ID")
        G.api(G.path(kind=="m",iid).."/notes/"..note.."/award_emoji","POST",{name="eyes"})
    end
    return T
end
