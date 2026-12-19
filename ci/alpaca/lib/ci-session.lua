return function(A,run,call,prefix)
    run("lease","acquire")
    local ok,err=pcall(function()
        run("prepare-mcp")
        -- Keep job credentials out of model processes.
        assert(A.exec((prefix or "").."set ALPACA_GITLAB_TOKEN=& set CI_JOB_TOKEN=& set CI_REPOSITORY_URL=& set GPGKEY=& lua ci/alpaca/run-t3.lua ci/alpaca/out/task.md")==0,"T3 failed")
    end)
    local scrub=call("scrub-t3")
    run("lease","release")
    assert(ok,err)
    assert(scrub==0,"T3 cleanup failed")
end
