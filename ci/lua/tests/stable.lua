local O=dofile("ci/lib/os.lua")
local a,b=string.rep("a",40),string.rep("b",40)
local function simulate(opts)
    local env={CI_COMMIT_BRANCH="main",CI_COMMIT_REF_PROTECTED="true",CI_PIPELINE_SOURCE="parent_pipeline",
        CI_JOB_NAME="UpdateStable",CI_COMMIT_SHA=b,OPI_MODE=opts.mode or "publish"}
    local pushes=0
    local mock=setmetatable({
        env=function(k)return env[k] end,
        read=function()return '{"primary":{"value":{"version":{"value":"2.4.0"}}}}' end,
        capture=function(args)
            if args[1]=="oscript" then return "stable-version="..(opts.version or "2.4.0"),0 end
            if args[3]=="--is-shallow-repository" then return "true",0 end
            if args[2]=="rev-parse" then return b,0 end
            if args[4]=="origin" then return (opts.current or a).."\trefs/heads/stable",0 end
            return a.."\trefs/tags/2.4.0\n"..(opts.tag or b).."\trefs/tags/2.4.0^{}",0
        end,
        run=function(args)
            if args[2]=="fetch" then assert(args[4]=="--unshallow");return 0 end
            if args[2]=="merge-base" then return opts.block and 1 or 0 end
            assert(args[2]=="push" and args[3]=="origin" and args[4]==b..":refs/heads/stable" and #args==4)
            pushes=pushes+1
            return 0
        end
    },{__index=O})
    local script=assert(loadfile("ci/lua/stable.lua"))
    setfenv(script,setmetatable({print=function()end,dofile=function(path)
        if path=="ci/lib/os.lua" then return mock end
        return dofile(path)
    end},{__index=_G}))
    local ok=pcall(script)
    assert(ok==not opts.reject and pushes==(opts.pushes or 0))
end
simulate({pushes=1})
simulate({mode="stable",current=b})
simulate({version="2.3.0",reject=true})
simulate({tag=a,reject=true})
simulate({mode="stable",tag=a,current=a})
simulate({block=true,reject=true})
print("Stable release checks passed")
