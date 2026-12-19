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
            local job,extra=agent.job,""
            if reason=="maintenance" then
                local note=assert(O.read(path):match("comment=(i%d+_%d+)"))
                assert(id=="nikita" and note:match("^i(%d+)_")==issue)
                job="Alpaca/Nikita/AlpacaAdmin"
                extra='    COMMENT: "'..note..'"\n'
            else
                assert(reason=="review" or reason=="comments")
            end
            local environment=check and "alpaca-watch" or "alpaca-"..id
            add("Alpaca_"..id,"process","job",string.format([[  environment: { name: %s, action: verify }
  resource_group: opi-alpaca-session
  variables:
    GIT_STRATEGY: clone
    GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-%s"
    FF_GIT_URLS_WITHOUT_TOKENS: "true"
    ALPACA_AGENT: "%s"
    ALPACA_ISSUE: "%s"
    ALPACA_REASON: "%s"
    ALPACA_BRANCH: "alpaca/%s"
    ALPACA_CYCLE: "1"
    ALPACA_MAX: "1"
    JOB_NAME: "%s"
    BUILD_NUMBER: "$CI_JOB_ID"
    BUILD_TAG: "gitlab-$CI_JOB_ID"
%s  script: [lua ci/alpaca/gitlab-worker.lua]
]]..((not check and (id=="polina" or id=="vitaly")) and "  artifacts: { paths: [verification.txt], expire_in: 1 day }" or ""),environment,id,id,issue,reason,issue,job,extra))
            if not check and (id=="polina" or id=="vitaly") then
                local name="Verify_"..id
                add(name,"verify","job",string.format([[  environment: null
  needs: [Alpaca_%s]
  variables: { VERIFY_ISSUE: "%s" }
  script: [lua ci/lua/plan.lua verify]
  artifacts:
    paths: [pipeline.yml]
    expire_in: 1 day]],id,issue))
                add("Build_"..id,"package","bridge",string.format([[  needs: [%s]
  trigger:
    include:
      - artifact: pipeline.yml
        job: %s
    strategy: mirror]],name,name))
            end
            count=count+1
        end
    end
    if count==0 then add("Idle","prepare","job","  environment: null\n  script: [echo Idle]") end
end
