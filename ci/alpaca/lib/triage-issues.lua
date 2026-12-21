-- One confidential issue per library. Recover a failed note POST without a second issue.
return function(G,T)
    local function owner(v)
        return v.author and v.author.id==3 and v.author.username=="KseniaTheAlpaca"
    end
    local function marker(sha,lib)
        return "<!-- opi-triage "..sha.." "..lib.." -->"
    end
    local function publish(group,rows)
        assert(group.active==0)
        if #rows==0 then return false end
        local open,known={},{}
        local sourceLib
        for _,v in ipairs(G.list("/issues?scope=all&labels=opi-triage&state=all")) do
            if owner(v) and type(v.description)=="string" then
                local sha,lib=v.description:match("^<!%-%- opi%-triage (%x+) ([%w_]+) %-%->")
                if lib then
                    if group.issue==v.iid then sourceLib=lib end
                    known[marker(sha,lib)]=v
                    if v.state=="opened" then open[lib]=v end
                end
            end
        end
        local context=group.agent and ("дочерней проверки задачи #"..group.issue) or "main"
        local origin=group.agent and ("Проверка ветки `alpaca/"..group.issue.."` в задаче #"..group.issue..
            ". SHA оркестратора на main `"..group.sha.."`. Падение на main не подтверждено.") or ("Коммит `"..group.sha.."`")
        for _,row in ipairs(rows) do
            local tag=marker(group.sha,row.lib)
            local issue=known[tag] or open[row.lib]
            if not issue and row.lib~=sourceLib then
                issue=G.api("/issues","POST",{title="[CI] "..(row.cause and row.cause.title or row.lib).." — падение тестов "..context,
                    description=tag.."\n\n"..origin.."\n\n"..T.summary(row),
                    confidential=true,labels="opi-triage"})
                known[tag]=issue
            end
            if row.lib~=sourceLib and known[tag] and issue.state=="opened" and issue.confidential and owner(issue) then
                local path=G.path(false,issue.iid)
                local sent=false
                for _,note in ipairs(G.list(path.."/notes")) do
                    if owner(note) and note.body:find(tag,1,true) then sent=true end
                end
                if not sent then
                    local current=G.api(path)
                    assert(current.confidential and current.state=="opened" and owner(current))
                    local task="@PolinaTheAlpaca Разбери падения "..row.lib..". "..origin.." Сравни среды, проверь gitlab_report и канонические исходники. Отдели факты от гипотез. Без правок и повторных прогонов на этапе разбора. Передавай исправление только при подтверждённой причине. Если не хватает диагностики, попроси Никиту проверить конкретный факт. Если требуется владелец, вызови wait_for_human.\n\n"
                    if row.cause and row.cause.stand then
                        task=task.."Проверь актуальность сбоя. Если проблема стенда подтверждена, передай Никите одно общее поручение по всем затронутым библиотекам. Не дублируй исправленное.\n\n"
                    end
                    G.comment(false,issue.iid,task..T.summary(row).."\n\n"..tag,true)
                    print("Triage queued for issue "..issue.iid)
                    return true
                end
            end
        end
        return false
    end
    return publish
end
