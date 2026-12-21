-- Save only edits made during this session. Keep main's scripts in the
-- working tree for the privileged publication steps, and the edits in Git.
return function(A)
    local names,code=A.capture({"git","ls-tree","-rz","--name-only","origin/main","--","ci/alpaca","ci/os/ConvertRu.os"})
    assert(code==0,"Cannot enumerate main tooling")
    local before={}
    for path in names:gmatch("[^%z]+") do
        if not A.is_feelings(path) then before[path]=assert(A.read(path,true),path) end
    end
    -- Never execute the issue's copies as privileged helpers. Give the editor
    -- the actual branch blobs separately, including previous review changes.
    local paths,status=A.capture({"git","diff","--no-renames","--name-only","-z","origin/main...HEAD","--","ci/alpaca","ci/os/ConvertRu.os"})
    assert(status==0,"Cannot compare issue tooling")
    local copies,listed={},{}
    for path in paths:gmatch("[^%z]+") do
        if before[path] then
            local mode,ok=A.capture({"git","ls-tree","HEAD","--",path})
            assert(ok==0,"Cannot inspect issue tooling")
            if mode:match("^100%d%d%d blob ") then
                local copy=A.out.."/branch/"..path
                local text,read=A.capture({"git","cat-file","blob","HEAD:"..path},true)
                assert(read==0,"Cannot read issue tooling")
                A.write(copy,text)
                copies[path]={path=copy,text=text,mode=mode:sub(1,6)}
                listed[#listed+1]=copy
            end
        end
    end
    if #listed>0 then
        local task=A.out.."/task.md"
        A.write(task,assert(A.read(task)).."\nВ ветке задачи уже изменены следующие файлы. Читай и редактируй их только в указанных копиях. Задание перенесёт правки в ветку. Оригиналы в ci/alpaca служат для запуска из main.\n"..table.concat(listed,"\n").."\n")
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
        for path,copy in pairs(copies) do
            assert(edits[path]==nil,"Issue branch has independent edits to "..path)
            local text=assert(A.read(copy.path,true),"Missing issue copy: "..path)
            if text~=copy.text then edits[path]=text end
        end
        local function git(...)
            assert(A.run({"git",...})==0,"Cannot stage agent tooling")
        end
        for path,text in pairs(edits) do
            -- Do not replace earlier work on this same file with a main overlay.
            if not copies[path] and A.run({"git","diff","--quiet","HEAD","origin/main","--",path})~=0 then
                assert(A.run({"git","diff","--quiet","origin/main...HEAD","--",path})==0,
                    "Issue branch has independent edits to "..path)
            end
            if text then
                local tmp=A.temp("overlay")
                A.write(tmp,(A.redact(text)))
                local hash,status=A.capture({"git","hash-object","-w","--path="..path,tmp})
                os.remove(tmp)
                assert(status==0 and A.trim(hash):match("^%x+$"))
                local mode=copies[path] and copies[path].mode or A.capture({"git","ls-tree","origin/main","--",path}):match("^(100%d%d%d) ")
                git("update-index","--add","--cacheinfo",assert(mode),A.trim(hash),path)
                git("update-index","--skip-worktree","--",path)
            else
                git("update-index","--force-remove","--",path)
                A.hide_overlay()
            end
        end
    end
end
