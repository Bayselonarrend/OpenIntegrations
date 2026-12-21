-- Git invokes the helper only during this command. Never write the token
-- to the clone's remote URL, an argument, or a credential store.
return function(A)
    local check=A.env("OPI_MODE")=="agent-check"
    local agent=A.env("ALPACA_AGENT")
    assert(agent=="nikita" or agent=="ruslan" or agent=="ksenia" or check)
    assert(A.env("CI_ENVIRONMENT_NAME")==(check and "alpaca-watch" or "alpaca-"..agent))
    assert(A.env(check and "CI_JOB_TOKEN" or "ALPACA_GITLAB_TOKEN")~="","Missing GitLab token")
    local url="http://127.0.0.1:8929/main/openintegrations-env.git"
    local function command(cwd,...)
        local args={"git"}
        if cwd then args={"git","-C",cwd} end
        local credentials=check and "username=gitlab-ci-token; echo password=$CI_JOB_TOKEN" or "username=oauth2; echo password=$ALPACA_GITLAB_TOKEN"
        local helper="!f() { if test x$1 = xget; then echo "..credentials.."; fi; }; f"
        for _,v in ipairs({"-c","http.followRedirects=false","-c","credential.helper=",
            "-c","credential.helper="..helper,...}) do args[#args+1]=v end
        return args
    end
    return url,command
end
