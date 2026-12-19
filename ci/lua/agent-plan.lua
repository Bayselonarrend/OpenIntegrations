return function(O,add,check)
    local A=dofile("ci/alpaca/lib/alpaca.lua")
    local count=0
    if not check then assert(O.run({"lua","ci/alpaca/watch.lua"})==0,"Mention scan failed") end
    for _,agent in ipairs(A.agents()) do
        local id=agent.id
        local path=A.out.."/trigger-"..id..".properties"
        if check or O.isfile(path) then
            local issue,reason=O.env("CHECK_ISSUE"),id=="ruslan" and "review" or "comments"
            if not check then
                local trigger=O.read(path)
                issue=trigger:match("issue=(%d+)")
                reason=trigger:match("reason=(%w+)")
            end
            assert(issue and issue:match("^[1-9]%d*$"),"Specify an open issue")
            assert(id:match("^[a-z]+$") and agent.job:match("^[%a/]+$"))
            assert(reason=="review" or reason=="comments","Maintenance requires the isolated admin workflow")
            local environment=check and "alpaca-watch" or "alpaca-"..id
            add("Alpaca_"..id,"process","job",string.format([[  environment: { name: %s, action: verify }
  resource_group: opi-alpaca-session
  variables:
    ALPACA_AGENT: "%s"
    ALPACA_ISSUE: "%s"
    ALPACA_REASON: "%s"
    ALPACA_BRANCH: "alpaca/%s"
    ALPACA_CYCLE: "1"
    ALPACA_MAX: "1"
    JOB_NAME: "%s"
    BUILD_NUMBER: "$CI_JOB_ID"
    BUILD_TAG: "gitlab-$CI_JOB_ID"
  script: [lua ci/alpaca/gitlab-worker.lua]
]],environment,id,issue,reason,issue,agent.job))
            count=count+1
        end
    end
    if count==0 then add("Idle","prepare","job","  environment: null\n  script: [echo Idle]") end
end
