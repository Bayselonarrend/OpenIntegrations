-- The trigger owns the stand for the entire child pipeline, including gaps between jobs.
local O = dofile("ci/lib/os.lua")
local mode = O.env("OPI_MODE")
local verify=arg[1]=="verify"
local vars={}
local function get(k) return vars[k] or O.env(k) end
if verify then
    -- Only the trusted checkout translates the worker's data into executable YAML.
    local issue=O.env("VERIFY_ISSUE")
    assert(issue:match("^[1-9]%d*$"))
    local request=O.trim(assert(O.read("verification.txt")))
    if request=="none" then
        O.write("pipeline.yml","workflow: { auto_cancel: { on_new_commit: none } }\nIdle: { tags: [opi-build], script: [echo Idle] }\n")
        return
    end
    local platform,lib=request:match("^(%w+) ([%w_]+)$")
    assert((platform=="os" or platform=="1c") and lib)
    mode="build"
    vars={BRANCH="alpaca/"..issue,ADDINS_BRANCH="addins-alpaca-"..issue,ALPACA_LIGHT=tostring(O.env("VERIFY_AGENT")=="vitaly"),
        UPLOAD_ARTIFACTS="false",REBUILD_ADDINS="false",SKIP_DB_UPDATE=tostring(platform=="os"),
        TEST_SUITE=platform,TEST_LANGUAGE="ru",TEST_LIBRARY=lib,OPI_MODE="build",
        GIT_DEPTH="1",GIT_CONFIG_GLOBAL="NUL",GIT_CONFIG_NOSYSTEM="1"}
end
local yaml = {[[workflow:
  auto_cancel:
    on_new_commit: none
stages: [prepare, process, commit, verify, package, docs, test_setup, core, tests, core_en, tests_en, server_ru_core, server_ru, server_en_core, server_en, save, finish]
.bridge:
  stage: package
default:
  tags: [opi-build]
  timeout: 3h
  after_script:
    - lua -e "os.remove('data.sqlite')"
.job:
  environment: { name: bigfloppa, action: verify }
  script: [lua ci/lua/big-floppa.lua]
  variables:
    FF_ENABLE_JOB_CLEANUP: "true"
.shared:
  extends: .job
  variables:
    GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-main"
    GIT_STRATEGY: fetch
    GIT_CHECKOUT: "false"
    FF_ENABLE_JOB_CLEANUP: "false"
]]}
local function add(name, stage, base, options)
    yaml[#yaml+1] = name..":\n  stage: "..stage.."\n  extends: ."..base.."\n"..(options or "")
end
local function testJobs(libs,prefix)
    -- The parent trigger leases the stand, including this checkout, until SaveTestData.
    local prepared=verify and [[  script:
    - lua ci/lua/big-floppa.lua
    - Set-Content -LiteralPath prepared.env -Encoding ascii -Value "OPI_PREPARED=$env:CI_PIPELINE_ID"
  artifacts:
    reports: { dotenv: prepared.env }
    expire_in: 1 day
]] or ""
    add("PrepareTests","test_setup","job",(verify and "  dependencies: [Commit]\n" or "")..[[  tags: [opi-tests]
  variables:
    GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-tests"
    GIT_STRATEGY: fetch
    FF_ENABLE_JOB_CLEANUP: "false"
    FF_GIT_URLS_WITHOUT_TOKENS: "true"
  after_script: []
]]..prepared)
    yaml[#yaml+1]=[[.test_slot:
  tags: [opi-tests]
  variables:
    GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-slot-$CI_CONCURRENT_ID"
    GIT_STRATEGY: empty
  dependencies: []
  after_script: []
  timeout: 6h
]]
    local function batch(names,label,core,tests,suite,lang)
        for _,lib in ipairs(names) do
            local selection=suite and (', TEST_SUITE: "'..suite..'", TEST_LANGUAGE: "'..lang..'"') or ""
            add(label..lib,lib=="Core" and core or tests,"test_slot",
            '  variables: { OPI_LIBRARY: "'..lib..'"'..selection..' }\n'..[[
  script:
    - Set-Location -LiteralPath "$env:CI_BUILDS_DIR/opi-tests"
    - lua ci/lua/run-tests.lua
  artifacts:
    when: always
    reports: { junit: test-results.xml }
    expire_in: 7 days]])
    end
    end
    if verify then
        local en=dofile("ci/lua/test-catalog.lua").select("en",vars.TEST_LIBRARY)
        batch(libs,"os_ru_","core","tests","os","ru")
        batch(en,"os_en_","core_en","tests_en","os","en")
        if vars.TEST_SUITE=="1c" then
            batch(libs,"server_ru_","server_ru_core","server_ru","1c","ru")
            batch(en,"server_en_","server_en_core","server_en","1c","en")
        end
    else
        batch(libs,prefix,"core","tests")
    end
    -- A failed generation skips PrepareTests. Never enter a previous
    -- pipeline's checkout in that case, even for its cleanup script.
    local guard=verify and [[    - |
      $ready = "$env:CI_BUILDS_DIR/opi-tests/.git/opi-tests-ready"
      if ($env:OPI_PREPARED -ne $env:CI_PIPELINE_ID -and (!(Test-Path -LiteralPath $ready) -or (Get-Content -LiteralPath $ready -Raw) -ne $env:CI_PIPELINE_ID)) {
        Write-Host "PrepareTests did not prepare this pipeline's workspace. No data saved."
        exit 0
      }
]] or ""
    add("SaveTestData","save","test_slot",[[  when: always
  environment: { name: bigfloppa, action: verify }
]]..(verify and "  dependencies: [PrepareTests]\n" or "")..[[  script:
]]..guard..[[    - Set-Location -LiteralPath "$env:CI_BUILDS_DIR/opi-tests"
    - |
      $env:OPI_AUTH = 'Authorization: Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("gitlab-ci-token:$env:CI_JOB_TOKEN"))
    - $env:GIT_INDEX_FILE = "$env:CI_PROJECT_DIR/test-index"
    - lua ci/lua/test-data.lua save
]])
end
if mode=="check" then
    add("Check","prepare","job")
    local suite=get("TEST_SUITE")
    if suite=="os_deb" or suite=="os_rpm" then
        assert(get("BRANCH")=="main" and get("ADDINS_BRANCH")=="addins")
        testJobs({"Core","Tar","7z"},suite.."_"..get("TEST_LANGUAGE").."_")
        -- A read-only rehearsal can run alongside the real stand.
        for i,chunk in ipairs(yaml) do
            yaml[i]=chunk:gsub("CI_BUILDS_DIR/opi%-tests","CI_BUILDS_DIR/opi-test-check")
        end
    end
elseif mode=="agent" or mode=="agent-check" then
    dofile("ci/alpaca/agent-plan.lua")(O,add,mode=="agent-check")
elseif mode=="edt" then
    add("CheckEDT","verify","job")
elseif mode=="sonar" then
    add("Sonar","verify","job")
elseif mode=="stable" then
    assert(get("BRANCH")=="main")
elseif mode=="publish" then
    assert(get("BRANCH")=="main" and tonumber(O.env("RELEASE_JOB"))>0,"Specify release_job on main")
    add("CheckOPM","prepare","job","  environment: { name: opi-opm, action: verify }\n  script: [lua ci/lua/publish.lua]")
    add("ValidateRelease","prepare","job",[[  artifacts:
    paths: [big-floppa-out/]
    expire_in: 1 day
]])
    add("PublishDocs_ru","process","job","  dependencies: []")
    add("PublishDocs_en","process","job","  dependencies: []\n  needs: [{ job: PublishDocs_ru, artifacts: false }]")
    add("PublishGit","commit","job","  dependencies: []")
    add("PublishOPM","verify","job","  dependencies: []\n  environment: { name: opi-opm, action: verify }")
    add("SourceForge","package","job","  dependencies: [ValidateRelease]")
elseif mode=="tests" then
    local tests=dofile("ci/lua/test-catalog.lua")
    local libs=tests.select(O.env("TEST_LANGUAGE"),O.env("TEST_LIBRARY"))
    local suite=O.env("TEST_SUITE")
    assert(suite:match("^[%w_]+$"))
    if suite:match("^cli") then assert(tonumber(O.env("RELEASE_JOB"))>0,"Specify release_job") end
    testJobs(libs,suite.."_"..O.env("TEST_LANGUAGE").."_")
elseif mode=="build" or mode=="generate" or mode=="package" or mode=="docs" then
    if mode=="build" or mode=="generate" then
        if get("REBUILD_ADDINS")=="true" then
            -- Cargo artifacts live in C:\Temp so the GitLab builds dir stays disposable.
            add("RebuildAddins",".pre","job",[[  timeout: 4h
  variables:
    OPI_ADDIN_CACHE: 'C:\Temp\opi-addins'
]])
        end
        add("Prepare","prepare","shared",'  variables: { GIT_CHECKOUT: "true" }')
        local previous = "Prepare"
        local seen = {}
        for name in O.read("ci/os/MainProcessingScript.os"):gmatch('Или Шаг = "([%w_]+)"') do
            assert(not seen[name], name)
            seen[name] = true
            add(name,"process","shared","  needs: ["..previous.."]\n  variables: { OPI_PROCESS_STEP: "..name.." }")
            previous = name
        end
        assert(seen.Dependencies and seen.TestCatalog and seen.SbslGenerator)
        add("Commit","commit","shared",[[  artifacts:
    paths: [generated.env]
    reports: { dotenv: generated.env }
    expire_in: 1 day]])
        if mode=="generate" then O.write("pipeline.yml",table.concat(yaml,"\n").."\n");return end
        add("OpiCliCheck","verify","job")
        if get("SKIP_DB_UPDATE")~="true" then add("OpiBaseUpdate","verify","job") end
    end
    if mode=="package" or mode=="docs" or not (get("ALPACA_LIGHT")=="true" and get("BRANCH"):match("^alpaca/%d+$")) then
        if mode~="docs" then add("OpiRelease","package","job",[[  artifacts:
    expire_in: 7 days
    paths: [big-floppa-out/]
]]) end
        for _,lang in ipairs({"ru","en"}) do
            add("Docs_"..lang,"docs","job", "  resource_group: opi-docs\n  dependencies: "..(mode=="build" and "[Commit]" or "[]"))
        end
    end
else error("Unknown mode") end
if mode=="publish" or mode=="stable" then
    add("UpdateStable","verify","job",[[  dependencies: []
  variables: { GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-stable", GIT_STRATEGY: fetch, GIT_DEPTH: "0" }
  script: [lua ci/lua/stable.lua]
]])
end
if verify then
    yaml[#yaml+1]="variables:"
    for key,value in pairs(vars) do yaml[#yaml+1]='  '..key..': "'..value..'"' end
    local libs=dofile("ci/lua/test-catalog.lua").select("ru",vars.TEST_LIBRARY)
    testJobs(libs,"Test_")
end
O.write("pipeline.yml",table.concat(yaml,"\n").."\n")
