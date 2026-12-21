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
        local open,known={},{}
        for _,v in ipairs(G.list("/issues?scope=all&labels=opi-triage&state=all")) do
            if owner(v) and type(v.description)=="string" then
                local sha,lib=v.description:match("^<!%-%- opi%-triage (%x+) ([%w_]+) %-%->")
                if lib then
                    known[marker(sha,lib)]=v
                    if v.state=="opened" then open[lib]=v end
                end
            end
        end
        for _,row in ipairs(rows) do
            local tag=marker(group.sha,row.lib)
            local issue=known[tag] or open[row.lib]
            if not issue then
                issue=G.api("/issues","POST",{title="[CI] "..(row.cause and row.cause.title or row.lib).." — падение тестов main",
                    description=tag.."\n\nКоммит `"..group.sha.."`\n\n"..T.summary(row),
                    confidential=true,labels="opi-triage"})
                known[tag]=issue
            end
            if known[tag] and issue.state=="opened" and issue.confidential and owner(issue) then
                local path=G.path(false,issue.iid)
                local sent=false
                for _,note in ipairs(G.list(path.."/notes")) do
                    if owner(note) and note.body:find(tag,1,true) then sent=true end
                end
                if not sent then
                    local current=G.api(path)
                    assert(current.confidential and current.state=="opened" and owner(current))
                    local task="@PolinaTheAlpaca Разбери падения "..row.lib.." на main. Сравни среды, проверь gitlab_report и канонические исходники. Отдели факты от гипотез. Без правок и повторных прогонов на этапе разбора. Передавай исправление только при подтверждённой причине. Если не хватает диагностики, попроси Никиту проверить конкретный факт. Если требуется владелец, вызови wait_for_human.\n\n"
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
