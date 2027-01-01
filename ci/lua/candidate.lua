-- Isolated component builds. Loaded from the protected CI revision before checkout.
local M={}
local function output(O,...)
    local text,code=O.capture({...})
    assert(code==0,"Cannot inspect candidate inputs")
    return O.trim(text)
end
local function sha(s)
    assert(#s==40 and s:match("^[a-f0-9]+$"),"Invalid candidate revision")
    return s
end
function M.guard(source,methods,names,id)
    assert(id:match("^[a-f0-9]+$") and #id==40)
    local calls={}
    for _,name in ipairs(names) do
        assert(name:match("^OPI_[%w_]+$"))
        calls[#calls+1]=('    Если Прав(OPI_Компоненты.ПолучитьКомпоненту("%s").Version(), 41) <> "+%s" Тогда ВызватьИсключение "Stale native component %s"; КонецЕсли;'):format(name,id,name)
    end
    assert(#calls>0 and #methods>0)
    for _,method in ipairs(methods) do
        assert(not method:find("[%(%)%%%.%[%]%+%*%?%-%^%$%s]"))
        local n
        source,n=source:gsub("(\n[ \t]*Процедура[ \t]+"..method.."%([ \t]*%)[ \t]*Экспорт[^\n]*\n)",function(line)
            return line..table.concat(calls,"\n").."\n"
        end)
        assert(n==1,"Missing or ambiguous exported test: "..method)
    end
    return source
end

-- The existing candidate ref and per-test Version() check are independent
-- of the compiler host. Check the Linux producer before creating or reusing a ref.
local function linuxBundles(O,names,tree,ci,input)
    local dir="big-floppa-out/native/"
    local fields={O.env("CI_PIPELINE_ID"),tree,ci,input}
    local archives={}
    for i,name in ipairs(names) do
        archives[i]=dir..name..".zip"
        fields[#fields+1]=sha(output(O,"git","hash-object","--no-filters",archives[i]))
    end
    assert(O.read(dir.."receipt")==table.concat(fields," "),"Wrong native build receipt")
    return archives,fields
end

function M.open(O)
    local input=O.env("CANDIDATE_COMPONENTS")
    if input=="" then return end
    local mode,suite=O.env("OPI_MODE"),O.env("TEST_SUITE")
    assert(mode=="build" or mode=="generate" or mode=="tests","Invalid candidate mode")
    assert(suite=="os" or suite=="1c","Unsupported candidate runtime")
    local lib=O.env("TEST_LIBRARY")
    assert(lib:match("^[%w_]+$") and lib~="all" and O.env("TEST_LANGUAGE")=="ru")
    assert(O.env("BRANCH"):match("^alpaca/%d+$") and O.env("ADDINS_BRANCH")=="addins")
    assert(O.env("REBUILD_ADDINS")=="false" and O.env("UPLOAD_ARTIFACTS")=="false")
    local target=sha(O.env("CANDIDATE_REVISION"))
    local ci=sha(O.env("CI_COMMIT_SHA"))
    local parts={}
    for part in input:gmatch("[^,]+") do
        assert(part:match("^[a-z0-9_]+$") and (not parts[#parts] or parts[#parts]<part))
        parts[#parts+1]=part
    end
    assert(#parts>0 and table.concat(parts,",")==input)
    local self={target=target}
    function self.install(build)
        local tree=sha(output(O,"git","rev-parse","HEAD:src/addins"))
        local key=tree.."-"..ci.."-"..table.concat(parts,"-")
        local ref="refs/heads/ci-artifacts/"..key
        local names,files={},{}
        for _,part in ipairs(parts) do
            local release=assert(O.read("src/addins/"..part.."/release.bat"))
            local first=#names
            for name in release:gmatch("LIB_NAME=(OPI_[%w_]+)") do
                names[#names+1]=name
                for _,lang in ipairs({"ru","en"}) do
                    files[#files+1]="src/"..lang.."/OInt/addins/"..name..".zip"
                    files[#files+1]="src/"..lang.."/BSL/OpenIntegrations/src/CommonTemplates/"..name.."/Template.addin"
                end
            end
            assert(#names>first,"Missing component name")
        end
        local function git(...)
            assert(O.run({"git",...})==0,"Candidate Git operation failed")
        end
        -- A network error must not look like a missing ref.
        local archives,fields
        if build and O.env("CANDIDATE_FUNCTIONAL")=="true" then
            archives,fields=linuxBundles(O,names,tree,ci,input)
        end
        local remote=output(O,"git","ls-remote","origin",ref)
        if remote=="" then
            assert(build and O.windows,"Missing candidate bundle")
            for _,file in ipairs(files) do
                if O.isfile(file) then assert(os.remove(file)) end
            end
            if archives then
                for i,archive in ipairs(archives) do
                    local data=assert(O.read(archive))
                    for j=4*i-3,4*i do O.write(files[j],data) end
                end
            else
                assert(O.exec("set OPI_CANDIDATE_ID="..tree.."&& cargo test --locked --manifest-path src/addins/commons/common-utils/Cargo.toml --lib")==0,"Candidate metadata test failed")
                for _,part in ipairs(parts) do
                    local dir="src/addins/"..part
                    assert(O.run({"cargo","test","--locked","--manifest-path",dir.."/Cargo.toml","--lib"})==0,"Native tests failed")
                    assert(O.exec("cd /d "..dir.." && set OPI_CANDIDATE_ID="..tree.."&& set CARGO_EXTRA=--locked&& call release.bat")==0,"Native build failed")
                end
            end
            for i=1,#files,4 do
                local hash=sha(output(O,"git","hash-object","--no-filters",files[i]))
                if archives then assert(hash==fields[4+math.ceil(i/4)],"Native archive changed") end
                for j=i+1,i+3 do
                    assert(output(O,"git","hash-object","--no-filters",files[j])==hash,"Inconsistent bundle copies")
                end
            end
            -- Build output and Cargo metadata must never enter the generated commit.
            if not archives then git("restore","--worktree","--","src/addins") end
            -- The CI checkout is disposable. Never move HEAD or overwrite an existing ref.
            git("read-tree","--empty")
            git("add","-f","--",unpack(files))
            local bundle=sha(output(O,"git","write-tree"))
            git("read-tree","HEAD")
            local commit=sha(output(O,"git","commit-tree",bundle,"-m","candidate-"..key))
            git("push","origin",commit..":"..ref)
        end
        git("fetch","--depth=1","origin",ref)
        local bundle=sha(output(O,"git","log","-1","--format=%T","FETCH_HEAD"))
        git("restore","--source=FETCH_HEAD","--worktree","--",unpack(files))
        if archives then
            for i,file in ipairs(files) do
                local hash=sha(output(O,"git","hash-object","--no-filters",file))
                assert(hash==fields[4+math.ceil(i/4)],"Native candidate does not match Linux build")
            end
        end
        self.id,self.bundle,self.names=tree,bundle,names
        self.receipt=table.concat({tree,bundle,ci,input}," ")
    end
    function self.instrument(platform)
        local catalog=dofile("ci/lua/test-catalog.lua")
        local path=platform=="os" and ("src/ru/OInt/tests/Modules/OPIt_"..lib..".os")
            or ("src/ru/BSL/Tests/src/CommonModules/OPIt_"..lib.."/Module.bsl")
        O.write(path,M.guard(assert(O.read(path)),catalog.methods("ru",lib),self.names,self.id))
    end
    return self
end
return M
