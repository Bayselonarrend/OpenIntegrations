-- Only native GitLab issue notes control the pause. The label is for display.
return function(A)
    local H={}
    local marker="<!-- alpaca-waiting-for-human -->"
    local label="waiting-for-human"

    function H.annotate(stamps)
        local waiting,ready
        for _,s in ipairs(stamps) do
            local internal=s.nativeIssue and s.internal and s.ownerId~=1 and A.trusted(s.login)
            if internal and (s.body:sub(1,#marker)==marker or s.body:match("^<!%-%- alpaca%-stop: [im]%d+_%d+ owner %-%->\r?\n<!%-%- alpaca%-waiting%-for%-human %-%->")) then
                waiting,ready=s,nil
            elseif waiting and internal and s.login==waiting.login
                and s.body:match("^<!%-%- alpaca%-attempt: i%d+_%d+ %-%->\r?\n<!%-%- alpaca%-resume: (i%d+_%d+) %-%->")==waiting.id then
                -- GitLab changes updated_at when the worker acknowledges the
                -- owner's note with eyes. Persist acceptance in the claim.
                s.resumeBoundary=ready or true
                waiting,ready=nil,nil
            elseif waiting and s.unedited and s.ownerId==1 and A.ieq(s.login,"bayselonarrend")
                and s.at>waiting.at and A.trim(s.body):lower()=="@"..waiting.login:lower().." готово" then
                ready=s
                s.resume=waiting.id
            end
        end
        stamps.waiting,stamps.ready=waiting,ready
    end

    function H.label(G,issue,paused)
        local field=paused and "add_labels" or "remove_labels"
        local ok=pcall(G.api,G.path(false,issue),"PUT",{[field]=label})
        if not ok then print("Cannot update waiting-for-human label; issue notes remain authoritative") end
    end

    function H.stop(G,issue,agent,body)
        local header,details=body:match("^(<!%-%- alpaca%-stop: [im]%d+_%d+ owner %-%->)\n(.*)$")
        if not header then return G.comment(false,issue,body,true) end
        local note=G.comment(false,issue,header.."\n"..marker.."\n"..details
            .."\n\nПосле устранения причины оставь в задаче новый комментарий `@"..agent.login.." готово`.",true)
        assert(note.internal and note.body:find(marker,1,true),"Missing internal pause note")
        H.label(G,issue,true)
    end

    function H.pause(G,issue,agent,text)
        assert(text~="" and #text<=2000 and not text:find("@",1,true))
        local body=marker.."\n<!-- alpaca -->\n\n@bayselonarrend, требуется твоё участие.\n\n"..text
            .."\n\nПосле выполнения оставь в этой задаче новый комментарий `@"..agent.login.." готово`."
        local note=G.comment(false,issue,body,true)
        assert(note.internal==true and note.body:sub(1,#marker)==marker,"Missing internal pause note")
        H.label(G,issue,true)
    end
    return H
end
