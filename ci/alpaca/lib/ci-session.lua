return function(A,run,call,prefix)
    run("lease","acquire")
    local mode=A.trim(A.read(A.out.."/mode.txt") or "")
    local tests=mode=="edit" or mode=="confirm"
    local ok,err=pcall(function()
        run("prepare-mcp")
        if tests then
            local profile=mode=="edit" and "vitaly" or "polina"
            assert(A.env("CI_ENVIRONMENT_NAME")=="alpaca-"..profile and A.env("GPGKEY")~="")
            local key=A.env("CI_PROJECT_DIR")..".tmp/opi-"..A.env("CI_JOB_ID")..".key"
            A.write(key,A.env("GPGKEY"))
            local started,code=pcall(A.run,{"gpg","--batch","--quiet","--yes","--no-symkey-cache",
                "--pinentry-mode","loopback","--passphrase-file",key,"--decrypt","--output","data.sqlite","data.sqlite.gpg"})
            assert(os.remove(key))
            assert(started and code==0,"Cannot prepare local tests")
        end
        local restore=mode=="pipelines" and dofile(A.lib.."/nikita-overlay.lua")(A)
        -- Keep job credentials out of model processes.
        local status=A.exec((prefix or "").."set ALPACA_GITLAB_TOKEN=& set CI_JOB_TOKEN=& set CI_REPOSITORY_URL=& set GPGKEY=& lua ci/alpaca/run-t3.lua ci/alpaca/out/task.md")
        if restore then restore() end
        assert(status==0,"T3 failed")
    end)
    local cleared=not tests or call("clear-secrets")==0
    local scrub=call("scrub-t3")
    run("lease","release")
    assert(cleared,"Local database cleanup failed")
    assert(ok,err)
    assert(scrub==0,"T3 cleanup failed")
end
