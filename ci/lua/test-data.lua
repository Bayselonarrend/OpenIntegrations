-- One encrypted input and one conditional fast-forward update per test pipeline.
local O=dofile("ci/lib/os.lua")
local env=O.env
local id,branch=env("CI_PIPELINE_ID"),env("BRANCH")
assert(id:match("^%d+$") and branch:match("^[%w_][%w_./%-]*$"))
assert(env("CI_COMMIT_REF_PROTECTED")=="true" and env("GPGKEY")~="")
local marker=".git/opi-tests-ready"
local encrypted="data.sqlite.gpg"
local dir=".git/opi-linux"
local linux=env("TEST_SUITE"):match("_deb$") or env("TEST_SUITE"):match("_rpm$")
local db=linux and dir.."/data.sqlite" or "data.sqlite"
local function run(...)
    assert(O.run({...})==0,select(1,...).." failed")
end
local function capture(...)
    local text,code=O.capture({...})
    assert(code==0,select(1,...).." failed")
    return O.trim(text)
end
local function remove(path)
    if O.isfile(path) then assert(os.remove(path)) end
end
local function cleanup()
    for _,path in ipairs({"data.sqlite",dir.."/data.sqlite"}) do
        for _,suffix in ipairs({"","-journal","-shm","-wal"}) do remove(path..suffix) end
    end
    remove(marker)
end
local function gpg(...)
    local pass=O.temp("test-key")
    O.write(pass,env("GPGKEY"))
    local ok,code=pcall(O.run,{"gpg","--batch","--quiet","--yes","--no-symkey-cache",
        "--pinentry-mode","loopback","--passphrase-file",pass,...})
    remove(pass)
    assert(ok and code==0,"GPG failed")
end
local function digest()
    assert(O.isfile(db),"Missing test database")
    assert(capture("sqlite3",db,"PRAGMA integrity_check;")=="ok","Invalid test database")
    local sum=capture("sqlite3",db,".sha3sum --schema")
    assert(sum:match("^%x+$"),"Cannot fingerprint test data")
    return sum
end
local release=env("OPI_MODE")=="publish" or env("OPI_MODE")=="verify_release"
local function prepare()
    -- Queued runs pin the code, but must consume updates saved by earlier runs.
    local source=(release or (tonumber(env("RELEASE_JOB")) or 0)>0) and env("CI_COMMIT_SHA") or "refs/remotes/origin/"..branch
    if release then
        assert(branch=="main" and capture("git","rev-parse","HEAD")==source,"Unexpected release checkout")
    end
    run("git","restore","--source="..source,"--worktree","--",encrypted)
    O.write(".git/opi-tests-base",capture("git","rev-parse",source..":"..encrypted))
    if linux then O.mkdirs(dir) end
    gpg("--output",db,"--decrypt",encrypted)
    if release and not linux then
        O.copy("service/last_build_hash.txt","last_build_hash.txt")
    elseif not linux then
        run("lua","ci/lua/place-build-hash.lua")
    end
    O.write(".git/opi-tests-before",digest())
    O.write(marker,id)
end
local function remote(...)
    run("git","--config-env=http.extraHeader=OPI_AUTH","-c","credential.helper=",...)
end
local function save()
    if digest()==O.read(".git/opi-tests-before") then
        print("Test data unchanged. No commit.")
        return
    end
    if env("OPI_MODE")=="check" then
        print("Rehearsal: discarding changes to the isolated test database.")
        return
    end
    run("sqlite3",db,"PRAGMA wal_checkpoint(TRUNCATE);")
    assert(not O.isfile(db.."-wal"),"SQLite still in use")
    local tmp=".git/opi-data-"..id..".gpg"
    gpg("--symmetric","--cipher-algo","AES256","--output",tmp,db)
    -- Keep the encrypted result on this runner if upstream data has changed.
    print("Encrypted test data: "..tmp)
    local ref="refs/heads/"..branch
    local url=env("CI_PROJECT_URL")..".git"
    remote("fetch","--no-tags","--depth=1",url,ref)
    local head=capture("git","rev-parse","FETCH_HEAD")
    assert(O.read(".git/opi-tests-base")==capture("git","rev-parse",head..":"..encrypted),
        "Remote test data changed. Encrypted result retained, no overwrite.")
    -- Use a private index based on the latest remote tree, never stage test output.
    assert(env("GIT_INDEX_FILE")~="")
    run("git","read-tree",head)
    local blob=capture("git","hash-object","-w","--no-filters",tmp)
    run("git","update-index","--cacheinfo","100644,"..blob..","..encrypted)
    local tree=capture("git","write-tree")
    local commit=capture("git","-c","user.name=Альпака Полина","-c","user.email=polina.alpaca@openintegrations.dev",
        "commit-tree",tree,"-p",head,"-m","Test data update (GitLab CI "..id..")")
    remote("push",url,commit..":"..ref)
    remove(tmp)
end
if arg[1]=="cleanup" then
    assert(release and env("CI_JOB_NAME"):match("^ReleaseCore_"))
    cleanup()
elseif arg[1]=="prepare" then
    if release then
        assert(env("TEST_LIBRARY")=="Core" and tonumber(env("RELEASE_JOB"))>0
            and env("CI_JOB_NAME")=="ReleaseCore_"..env("TEST_SUITE").."_"..env("TEST_LANGUAGE"))
    else
        assert(env("CI_JOB_NAME")=="PrepareTests")
    end
    cleanup()
    local ok,err=pcall(prepare)
    if not ok then cleanup();error(err) end
else
    assert(arg[1]=="save" and env("CI_JOB_NAME")=="SaveTestData")
    assert(O.read(marker)==id,"Test workspace belongs to another pipeline")
    -- Pinned suites compare the same commit. Keep cleanup but never move the topic ref.
    if env("CANDIDATE_REVISION")~="" or (tonumber(env("RELEASE_JOB")) or 0)>0 then cleanup();return end
    local ok,err=pcall(save)
    cleanup()
    assert(ok,err)
end
