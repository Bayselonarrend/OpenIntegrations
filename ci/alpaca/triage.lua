local A=dofile("ci/alpaca/lib/alpaca.lua")
local G=dofile(A.lib.."/gitlab.lua")(A)
local T=dofile(A.lib.."/triage.lua")(G)
local publish=arg[1]=="publish"
if publish then
    assert(A.env("CI_PIPELINE_SOURCE")=="schedule" and A.env("CI_COMMIT_REF_PROTECTED")=="true")
    assert(A.env("CI_COMMIT_BRANCH")=="main" and A.env("CI_PROJECT_ID")=="1")
    assert(A.env("CI_JOB_NAME")=="PolinaTriage" and A.env("CI_ENVIRONMENT_NAME")=="alpaca-ksenia")
    assert(A.env("OPI_MODE")=="agents" and A.env("OPI_TRIAGE")=="publish")
end
local queue=dofile(A.lib.."/triage-issues.lua")(G,T)
local since=os.date("!%Y-%m-%d",os.time()-6*86400)
-- Do not open issues for historical migration checks.
if since<"2026-12-20" then since="2026-12-20" end
local report={"# Полина · падения тестов main и проверок агентов"}
for _,group in ipairs(T.groups(since)) do
    if group.sha==A.env("OPI_TRIAGE_SKIP_SHA") then
        report[#report+1]="Прогон заменён, поручения отключены для "..group.sha
    elseif #group.failed>0 then
        local context=group.agent and ("проверка задачи #"..group.issue.." · ") or "main · "
        report[#report+1]="## "..context..group.sha.." · незавершённых прогонов "..group.active
        if group.active==0 or arg[1]=="preview" then
            local rows=T.collect(group)
            if #group.interrupted>0 then
                report[#report+1]="Без результата (server_timeout_running), задания GitLab: "..table.concat(group.interrupted,", ")
            end
            for _,row in ipairs(rows) do
                report[#report+1]="### "..row.lib
                report[#report+1]=T.summary(row)
            end
            if publish and queue(group,rows) then break end
        end
    end
end
A.mkdirs(A.out)
A.write(A.out.."/triage.md",table.concat(report,"\n\n").."\n")
print("Triage report written to "..A.out.."/triage.md")
