-- Save only edits made during this session. Keep main's scripts in the
-- working tree for the privileged publication steps, and the edits in Git.
return function(A)
    local names,code=A.capture({"git","ls-tree","-rz","--name-only","origin/main","--","ci/alpaca","ci/os/ConvertRu.os"})
    assert(code==0,"Cannot enumerate main tooling")
    local before={}
    for path in names:gmatch("[^%z]+") do
        if not A.is_feelings(path) then before[path]=assert(A.read(path,true),path) end
    end
    return function()
        local edits={}
        for path,original in pairs(before) do
            local text=A.read(path,true)
            if text~=original then
                edits[path]=text or false
                A.write(path,original)
            end
        end
        local function git(...)
            assert(A.run({"git",...})==0,"Cannot stage agent tooling")
        end
        for path,text in pairs(edits) do
            -- Do not replace earlier work on this same file with a main overlay.
            if A.run({"git","diff","--quiet","HEAD","origin/main","--",path})~=0 then
                assert(A.run({"git","diff","--quiet","origin/main...HEAD","--",path})==0,
                    "Issue branch has independent edits to "..path)
            end
            if text then
                local tmp=A.temp("overlay")
                A.write(tmp,(A.redact(text)))
                local hash,status=A.capture({"git","hash-object","-w","--path="..path,tmp})
                os.remove(tmp)
                assert(status==0 and A.trim(hash):match("^%x+$"))
                local mode=A.capture({"git","ls-tree","origin/main","--",path}):match("^(100%d%d%d) ")
                git("update-index","--add","--cacheinfo",assert(mode),A.trim(hash),path)
                git("update-index","--skip-worktree","--",path)
            else
                git("update-index","--force-remove","--",path)
                A.hide_overlay()
            end
        end
    end
end
