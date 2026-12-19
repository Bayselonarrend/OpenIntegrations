return function(O,add,check)
    local A=dofile("ci/alpaca/lib/alpaca.lua")
    local count=0
    local selected=O.env("SELECTED_AGENT")
    assert(check or selected~="all")
    for _,agent in ipairs(A.agents()) do
        local id=agent.id
        if selected==id or selected=="all" then
            local issue,reason=O.env("CHECK_ISSUE"),id=="ruslan" and "review" or "comments"
            local note=O.env("MAINTENANCE_NOTE")
            if not check and note~="" then reason="maintenance" end
            assert(issue and issue:match("^[1-9]%d*$"),"Specify an open issue")
            assert(id:match("^[a-z]+$") and agent.job:match("^[%a/]+$"))
            local job,extra=agent.job,""
            if reason=="maintenance" then
                assert(id=="nikita" and note:match("^i(%d+)_%d+$")==issue)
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
    ALPACA_MAX: "3"
    ALPACA_ADDINS: "addins-alpaca-%s"
    JOB_NAME: "%s"
    BUILD_NUMBER: "$CI_JOB_ID"
    BUILD_TAG: "gitlab-$CI_JOB_ID"
%s  script: [lua ci/alpaca/gitlab-worker.lua]
  after_script: [lua ci/alpaca/lease.lua cleanup]
]]..((not check and (id=="polina" or id=="vitaly")) and "  artifacts: { paths: [verification.txt, claim.json], expire_in: 1 day }" or ""),environment,id,id,issue,reason,issue,issue,job,extra))
            if not check and (id=="polina" or id=="vitaly") then
                local name="Verify_"..id
                add(name,"verify","job",string.format([[  environment: null
  needs: [Alpaca_%s]
  variables: { VERIFY_ISSUE: "%s", VERIFY_AGENT: "%s" }
  script: [lua ci/lua/plan.lua verify]
  artifacts:
    paths: [pipeline.yml]
    expire_in: 1 day]],id,issue,id))
                add("Build_"..id,"package","bridge",string.format([[  needs: [%s]
  resource_group: opi-windows-stand
  trigger:
    include:
      - artifact: pipeline.yml
        job: %s
    strategy: mirror]],name,name))
                add("Finish_"..id,"finish","job",string.format([[  when: always
  environment: { name: alpaca-%s, action: verify }
  dependencies: [Alpaca_%s]
  variables:
    ALPACA_AGENT: "%s"
    ALPACA_ISSUE: "%s"
    ALPACA_BRANCH: "alpaca/%s"
    JOB_NAME: "%s"
    BUILD_NUMBER: "$CI_JOB_ID"
    GIT_STRATEGY: clone
  script: [lua ci/alpaca/gitlab-finish.lua]
]],id,id,id,issue,issue,job))
            end
            count=count+1
        end
    end
    assert(count>0,"Unknown agent")
end
