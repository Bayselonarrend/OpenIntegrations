-- The trigger owns the stand for the entire child pipeline, including gaps between jobs.
local O = dofile("ci/lib/os.lua")
local mode = O.env("OPI_MODE")
local parallel=O.env("CANDIDATE_PARALLEL")=="true"
local functional=O.env("CANDIDATE_FUNCTIONAL")=="true"
local function pinnedLibrary()
    local sha,lib=O.env("CANDIDATE_REVISION"),O.env("TEST_LIBRARY")
    return O.env("BRANCH"):match("^alpaca/%d+$") and #sha==40 and sha:match("^[0-9a-f]+$")
        and O.env("TEST_LANGUAGE")=="ru" and lib:match("^%w[%w_]*$") and lib:lower()~="all"
end
if functional then
    assert(mode=="build" and pinnedLibrary(),"Expected pinned library build")
    assert(O.env("TEST_SUITE")=="1c" or (O.env("TEST_SUITE")=="os" and parallel),"Expected 1c or parallel os")
    assert(O.env("UPLOAD_ARTIFACTS")~="true" and O.env("REBUILD_ADDINS")~="true" and O.env("ALPACA_LIGHT")~="true")
end
if parallel then
    local sha,lib=O.env("CANDIDATE_REVISION"),O.env("TEST_LIBRARY")
    assert(mode=="build" and pinnedLibrary())
    assert(O.env("TEST_SUITE")=="os")
    assert(O.env("UPLOAD_ARTIFACTS")~="true" and O.env("REBUILD_ADDINS")~="true")
    -- A new library has no generated catalog on main. Check source registration
    -- before the expensive build, then check the generated catalog in PrepareTests.
    if O.env("GITLAB_CI")=="true" then
        local ref="refs/heads/"..O.env("BRANCH")
        assert(O.run({"git","fetch","--no-tags","--depth=1","origin",ref})==0,"Cannot fetch candidate")
        local tip,status=O.capture({"git","rev-parse","FETCH_HEAD"})
        assert(status==0 and O.trim(tip)==sha,"Candidate branch changed")
        local path="src/ru/BSL/Tests/src/CommonModules/OPIt_"..lib.."/Module.bsl"
        assert(O.run({"git","cat-file","-e",sha..":"..path})==0,"Missing canonical test module for "..lib)
    end
end
local yaml = {[[workflow:
  auto_cancel:
    on_new_commit: none
stages: [prepare, release_build, release_test, site_ru, process, commit, verify, release_export, package, site_build, docs, test_setup, core, tests, save]
default:
  tags: [opi-build]
  timeout: 3h
]]..dofile("ci/lua/onescript.lua")(mode,O.env("TEST_SUITE"))..[[  after_script:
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
    add("PrepareTests","test_setup","job",(parallel and "  needs: [{ job: Commit, artifacts: true }]\n" or "")..[[  tags: [opi-tests]
  variables:
    GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-tests"
    GIT_STRATEGY: fetch
    FF_ENABLE_JOB_CLEANUP: "false"
    FF_GIT_URLS_WITHOUT_TOKENS: "true"
  after_script: []
]])
    yaml[#yaml+1]=[[.test_slot:
  tags: [opi-tests]
  variables:
    GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-slot-$CI_CONCURRENT_ID"
    GIT_STRATEGY: empty
  after_script: []
  timeout: 6h
]]
    for _,lib in ipairs(libs) do
        local inputs="  dependencies: []\n"
        if parallel then
            local source=lib=="Core" and "PrepareTests" or prefix.."Core"
            inputs="  needs: [{ job: "..source..", artifacts: false }]\n"
        end
        add(prefix..lib,lib=="Core" and "core" or "tests","test_slot",
            inputs..'  variables: { OPI_LIBRARY: "'..lib..'" }\n'..[[
  script:
    - Set-Location -LiteralPath "$env:CI_BUILDS_DIR/opi-tests"
    - lua ci/lua/run-tests.lua
  artifacts:
    when: always
    paths: [candidate.txt]
    reports: { junit: test-results.xml }
    expire_in: 7 days]])
    end
    add("SaveTestData","save","test_slot",[[  when: always
  dependencies: []
  environment: { name: bigfloppa, action: verify }
  script:
    - |
      if ($env:CANDIDATE_PARALLEL -eq "true") {
        $ready = "$env:CI_BUILDS_DIR/opi-tests/.git/opi-tests-ready"
        if (!(Test-Path -LiteralPath $ready) -or (Get-Content -Raw -LiteralPath $ready) -ne $env:CI_PIPELINE_ID) { exit 0 }
      }
    - Set-Location -LiteralPath "$env:CI_BUILDS_DIR/opi-tests"
    - |
      $env:OPI_AUTH = 'Authorization: Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("gitlab-ci-token:$env:CI_JOB_TOKEN"))
    - $env:GIT_INDEX_FILE = "$env:CI_PROJECT_DIR/test-index"
    - lua ci/lua/test-data.lua save
]])
end
local function linuxJobs(suite,requested,libs,grouped,isolated,embedded)
    local onec=suite=="1c_linux"
    if onec and not isolated then
        assert(O.env("BRANCH")=="main" and O.env("ADDINS_BRANCH")=="addins",
            "1c_linux requires main and addins")
    end
    assert(O.env("CANDIDATE_COMPONENTS")=="","Linux probe is not native acceptance")
    local runtime=[[  tags: [opi-linux]
  image: opi-runtime:local
  variables:
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
]]
    local json=dofile("ci/lib/json.lua")
    local catalog=json.decode(assert(O.read("/opt/opi/services.json"),"Missing OpiLinux service catalog"))
    if isolated then
        assert(requested=="Core" or catalog[requested],"Branch check requires a local fixture")
        runtime=runtime.."  environment: null\n"
    end
    if grouped then
        local selected={"Core"}
        local remaining={}
        for lib in pairs(catalog) do remaining[lib]=true end
        for _,lib in ipairs(libs) do
            if catalog[lib] and lib~="Core" then
                selected[#selected+1]=lib
                remaining[lib]=nil
            end
        end
        assert(#selected>1 and not next(remaining),"Service catalog differs from test catalog")
        libs=selected
        runtime=runtime..'    OPI_SERVICE_SUITES: "'..table.concat(selected,",")..'"\n'
    end
    local setup=""
    if embedded then
        runtime=runtime.."  before_script: []\n"
        setup='    - export CANDIDATE_REVISION="${OPI_REVISION:?missing generated revision}" OPI_MODE=branch_check TEST_SUITE='..suite..' CANDIDATE_PARALLEL=false CANDIDATE_FUNCTIONAL=false\n'
    end
    local builder=onec and "BuildOneC" or "BuildOInt"
    add(builder,"package","job",runtime..(embedded and "  needs: [{ job: Commit, artifacts: true }]\n" or "")..(isolated and "" or "  environment: null\n")..[[  script:
]]..setup..[[    - lua ci/lua/linux-package.lua build
  artifacts:
    expire_in: 1 day
    paths: [linux-package/]
]])
    local services,aliases={},{}
    local function register(svc)
        assert(svc.alias:match("^[a-z][a-z0-9%-]*$") and svc.name:match("^[%w./_:%-]+$"))
        local spec=json.encode(svc)
        assert(not aliases[svc.alias] or aliases[svc.alias]==spec,"Conflicting service alias")
        if not aliases[svc.alias] then services[#services+1]=svc end
        aliases[svc.alias]=spec
    end
    for _,lib in ipairs(libs) do
        local entry=catalog[lib]
        if entry then
            register(entry.service)
            for _,svc in ipairs(entry.extra or {}) do register(svc) end
        end
    end
    if #services>0 then runtime=runtime.."  services: "..json.encode(services).."\n" end
    local steps={runtime.."  needs: [{ job: "..builder..", artifacts: true }"..(embedded and ", { job: Commit, artifacts: true }" or "").."]\n  script:\n"..setup.."    - lua ci/lua/linux-package.lua prepare"}
    for _,lib in ipairs(libs) do
        assert(lib:match("^[a-zA-Z0-9_]+$"))
        local prefix=""
        if catalog[lib] then
            local host=catalog[lib].service.alias
            steps[#steps+1]="    - python3 /opt/opi/fixtures.py "..lib.." "..host
            prefix="OINT_TESTS_LOCALHOST="..host.." "
        end
        local command=onec and "probe-onec test" or "lua ci/lua/run-tests.lua"
        if isolated and onec then command="probe-onec test --stdin < data.sqlite" end
        steps[#steps+1]="    - "..prefix.."OPI_LIBRARY="..lib.." "..command
        if catalog[lib] then steps[#steps+1]="    - python3 /opt/opi/fixtures.py --restore" end
        if not onec then steps[#steps+1]="    - mv test-results.xml junit-"..lib..".xml" end
    end
    steps[#steps+1]=[[  after_script:
    - rm -f .git/opi-baseline.sqlite data.sqlite data.sqlite-shm data.sqlite-journal data.sqlite-wal
  artifacts:
    when: always
    reports: { junit: "junit-*.xml" }]]
    add(embedded and "CheckLinux" or "PrepareTests","test_setup","job",table.concat(steps,"\n"))
end
local function siteJobs(publish)
    for _,lang in ipairs({"ru","en"}) do
        local builder="BuildDocs_"..lang
        local inputs=mode=="build" and "[Commit]" or "[]"
        add(builder,publish and "release_test" or "site_build","job",[[  tags: [opi-linux]
  image: opi-runtime:local
  environment: null
  before_script: []
  after_script: []
  variables:
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
  dependencies: ]]..inputs.."\n  script: [python3 -B ci/lua/docs_site.py build "..lang.."]\n"..[[  artifacts:
    paths: [site-output/]
    expire_in: 1 day]])
        local deps=mode=="build" and "Commit, "..builder or builder
        local options="  resource_group: opi-docs\n  dependencies: ["..deps.."]\n  script: [python -B ci/lua/docs_site.py install "..lang.."]"
        add((publish and "PublishDocs_" or "Docs_")..lang,publish and (lang=="ru" and "site_ru" or "process") or "docs","job",options)
    end
end
if mode=="check" then
    add("Check","prepare","job")
    local suite=O.env("TEST_SUITE")
    if suite=="os_deb" or suite=="os_rpm" then
        assert(O.env("BRANCH")=="main" and O.env("ADDINS_BRANCH")=="addins")
        testJobs({"Core","Tar","7z"},suite.."_"..O.env("TEST_LANGUAGE").."_")
        -- A read-only rehearsal can run alongside the real stand.
        for i,chunk in ipairs(yaml) do
            yaml[i]=chunk:gsub("CI_BUILDS_DIR/opi%-tests","CI_BUILDS_DIR/opi-test-check")
        end
    end
elseif mode=="edt" then
    add("CheckEDT","verify","job")
elseif mode=="sonar" then
    add("Sonar","verify","job")
elseif mode=="stable" then
    assert(O.env("BRANCH")=="main")
elseif mode=="publish" or mode=="verify_release" then
    assert(O.env("BRANCH")=="main" and O.env("RELEASE_JOB"):match("^[1-9]%d*$"),"Specify release_job on main")
    if mode=="verify_release" then
        add("ValidateRelease","prepare","job",[[  tags: [opi-linux]
  image: opi-runtime:local
  environment: null
  variables:
    GET_SOURCES_ATTEMPTS: "2"
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
  script: [python3 ci/lua/release_guard.py collect]
]])
    else
    add("CheckOPM","prepare","job","  environment: { name: opi-opm, action: verify }\n  script: [lua ci/lua/publish.lua]")
    add("ValidateRelease","prepare","job",[[  artifacts:
    paths: [big-floppa-out/]
    expire_in: 1 day
]])
    end
    for _,lang in ipairs({"ru","en"}) do
        add("ReleaseInno_"..lang,"release_test","job",[[  tags: [opi-linux]
  image: opi-runtime:local
  environment: null
  before_script: []
  dependencies: []
  variables:
    GET_SOURCES_ATTEMPTS: "2"
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
  script:
    - python3 ci/lua/release_guard.py inno ]]..lang..[[

    - env -i HOME="$HOME" PATH="$PATH" WINEPREFIX="$WINEPREFIX" WINEARCH=win32 WINEDEBUG=-all python3 /opt/opi/check-inno.py big-floppa-out ]]..lang.."\n")
        for _,suite in ipairs({"os_linux","1c_linux"}) do
            local suffix=suite.."_"..lang
            local image=[[  tags: [opi-linux]
  image: opi-runtime:local
  before_script: []
  variables:
    GET_SOURCES_ATTEMPTS: "2"
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
]]
            local setup="    - export TEST_SUITE="..suite.." TEST_LANGUAGE="..lang.." TEST_LIBRARY=Core OPI_LIBRARY=Core ADDINS_BRANCH=addins\n"
            add("ReleaseBuild_"..suffix,"release_build","job",image..[[  environment: null
  dependencies: []
  script:
]]..setup..[[    - lua ci/lua/linux-package.lua build
  artifacts:
    paths: [linux-package/]
    expire_in: 1 day
]])
            local command=suite=="1c_linux" and "probe-onec test" or "lua ci/lua/run-tests.lua"
            local report=suite=="1c_linux" and "junit-Core.xml" or "test-results.xml"
            local lock=suite=="1c_linux" and "  resource_group: opi-release-onec\n" or ""
            add("ReleaseCore_"..suffix,"release_test","job",image..lock.."  dependencies: [ReleaseBuild_"..suffix.."]\n  script:\n"..setup..
                "    - lua ci/lua/linux-package.lua prepare\n    - "..command.."\n  artifacts:\n    reports: { junit: "..report.." }")
        end
    end
    -- Each Windows runner job installs the same sealed OSPX into its own
    -- checkout. Distribution tests create a disposable container per job.
    -- One lease per language limits simultaneous clones across release pipelines.
    -- Keep these in release_test: a failed install must block every public write.
    for _,suite in ipairs({"os","cli","os_deb","os_rpm","cli_deb","cli_rpm"}) do
        local windows=suite=="os" or suite=="cli"
        local setup=windows and dofile("ci/lua/onescript.lua")("tests",suite) or "  before_script: []\n"
        for _,lang in ipairs({"ru","en"}) do
            add("ReleaseCore_"..suite.."_"..lang,"release_test","job",[[  tags: [opi-tests]
  resource_group: opi-release-core-]]..lang..[[

  dependencies: []
  variables:
    GET_SOURCES_ATTEMPTS: "2"
    GIT_STRATEGY: clone
    GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-rc-$CI_CONCURRENT_ID"
]]..setup..[[  script:
    - $env:TEST_SUITE = ']]..suite..[['
    - $env:TEST_LANGUAGE = ']]..lang..[['
    - $env:TEST_LIBRARY = 'Core'
    - $env:OPI_LIBRARY = 'Core'
    - lua ci/lua/test-data.lua prepare
    - lua ci/lua/run-tests.lua
  after_script:
    - lua ci/lua/test-data.lua cleanup
  artifacts:
    when: always
    reports: { junit: test-results.xml }
]])
        end
    end
    -- Keep the Windows lease in the parent through all suites. A grandchild
    -- has its own jobs and variables, and never tries to acquire that lease.
    local full=mode=="publish" or O.env("TEST_LIBRARY")=="all"
    assert(full or O.env("TEST_LIBRARY")=="Core","Choose Core or all for release verification")
    local scope=full and "all" or "Core"
    local suites=full and {"1c","1cf","cli","cli_deb","cli_rpm","os","os_deb","os_rpm"} or {"1c","1cf"}
    local stages={}
    add("PlanAcceptance","release_build","job",[[  tags: [opi-linux]
  image: opi-runtime:local
  environment: null
  before_script: []
  dependencies: []
  variables:
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
  script: [python3 -B ci/lua/release_matrix.py ]]..scope..[[]
  artifacts:
    paths: [release-matrix/]
    expire_in: 7 days
]])
    for _,suite in ipairs(suites) do
        for _,lang in ipairs({"ru","en"}) do
            local key=suite.."_"..lang
            local stage="accept_"..key
            stages[#stages+1]=stage
            yaml[#yaml+1]="Accept_"..key..":\n  stage: "..stage.."\n"..[[  inherit:
    variables: false
  trigger:
    include:
      - artifact: release-matrix/]]..key..[[.yml
        job: PlanAcceptance
    forward:
      yaml_variables: false
      pipeline_variables: false
    strategy: mirror
]]
        end
    end
    yaml[1]=yaml[1]:gsub("release_test, site_ru","release_test, "..table.concat(stages,", ")..", site_ru",1)
    if mode=="verify_release" then
        O.write("pipeline.yml",table.concat(yaml,"\n").."\n")
        return
    end
    siteJobs(true)
    add("PublishGit","commit","job","  dependencies: []")
    add("PublishOPM","verify","job","  dependencies: [ValidateRelease]\n  environment: { name: opi-opm, action: verify }")
    add("SourceForge","package","job","  dependencies: [ValidateRelease]")
    add("VerifyDownloads","docs","job",[[  dependencies: [ValidateRelease]
  environment: null
  script: [python ci/lua/release_guard.py mirrors]
]])
elseif mode=="tests" or mode=="branch_check" then
    local isolated=mode=="branch_check"
    if isolated then
        assert(pinnedLibrary() and O.env("ADDINS_BRANCH")=="addins" and O.env("RELEASE_JOB")=="0")
        assert(O.env("TEST_SUITE")=="1c_linux" or O.env("TEST_SUITE")=="os_linux")
    end
    -- Plan runs on protected main. A new library exists only on BRANCH until merge.
    local branch=O.env("BRANCH")
    if branch~="" and branch~="main" and O.env("GITLAB_CI")=="true" then
        assert(branch:match("^[%w_][%w_./%-]*$") and not branch:find("..",1,true),"Invalid branch")
        assert(O.run({"git","check-ref-format","--branch",branch})==0,"Invalid branch")
        local ref="refs/heads/"..branch
        assert(O.run({"git","fetch","--no-tags","--depth=1","origin","+"..ref..":refs/remotes/origin/"..branch})==0,"Cannot fetch "..branch)
        assert(O.run({"git","checkout","origin/"..branch,"--","service/yaxunit_conf"})==0,"Cannot read test catalog from "..branch)
    end
    local tests=dofile("ci/lua/test-catalog.lua")
    local requested=O.env("TEST_LIBRARY")
    local grouped=requested=="services"
    local libs=tests.select(O.env("TEST_LANGUAGE"),grouped and "all" or requested)
    local suite=O.env("TEST_SUITE")
    assert(suite:match("^[%w_]+$"))
    assert(not grouped or suite=="1c_linux" or suite=="os_linux","services requires a Linux suite")
    if suite:match("^cli") then assert(tonumber(O.env("RELEASE_JOB"))>0,"Specify release_job") end
    if (suite=="1c" or suite=="1cf") and (tonumber(O.env("RELEASE_JOB")) or 0)>0 then
        assert(branch=="main" and O.env("ADDINS_BRANCH")=="addins" and O.env("CANDIDATE_COMPONENTS")==""
            and O.env("CANDIDATE_REVISION")=="","Release 1C tests require unmodified main")
    elseif suite=="1c" and (O.env("CANDIDATE_COMPONENTS")~="" or pinnedLibrary()) then
        -- Update the shared IB while holding the same stand lease as the tests.
        add("OpiBaseUpdate","verify","job")
    end
    if suite=="os_linux" or suite=="1c_linux" then
        linuxJobs(suite,requested,libs,grouped,isolated,false)
    else
        testJobs(libs,suite.."_"..O.env("TEST_LANGUAGE").."_")
    end
elseif mode=="build" or mode=="generate" or mode=="package" or mode=="docs" then
    if mode=="build" or mode=="generate" then
        if O.env("REBUILD_ADDINS")=="true" then
            -- Cargo artifacts live in C:\Temp so the GitLab builds dir stays disposable.
            add("RebuildAddins",".pre","job",[[  timeout: 4h
  variables:
    OPI_ADDIN_CACHE: 'C:\Temp\opi-addins'
]])
        end
        local steps={}
        local host={Dependencies=true,SonarQubeMethods=true,
            AILocalizationMethods=true,DraftMethods=true}
        local services={LocalUpdater=true,McpTesting=true,CliServerTesting=true}
        if functional then
            assert(O.env("ADDINS_BRANCH")=="addins")
            local native=O.env("CANDIDATE_COMPONENTS")~="" and "      - big-floppa-out/native/\n" or ""
            for name in O.read("ci/lua/generation.txt"):gmatch("%S+") do steps[#steps+1]=name end
            -- Hash the complete generated sources, including the SBSL adapters.
            assert(steps[1]=="DictionariesMethods" and steps[#steps]=="HashSumGenerator")
            table.remove(steps)
            add("GenerateLinux",".pre","job",[[  image: opi-runtime:local
  tags: [opi-linux]
  environment: null
  before_script: []
  variables:
    GIT_STRATEGY: clone
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
  script: [python3 -B ci/lua/generate.py]
  artifacts:
    paths:
      - big-floppa-out/generated.id
      - big-floppa-out/generated.patch
]]..native..[[
    expire_in: 1 day]])
        end
        local handoff=functional and "  needs: [{ job: GenerateLinux, artifacts: true }]\n" or ""
        add("Prepare","prepare","shared",handoff..'  variables: { GIT_CHECKOUT: "true" }')
        local previous = "Prepare"
        local seen = {}
        for name in O.read("ci/os/MainProcessingScript.os"):gmatch('Или Шаг = "([%w_]+)"') do
            assert(not seen[name], name)
            seen[name] = true
            if functional and services[name] then
                services[name]=nil -- Built and tested together in OpiCliCheck after Commit.
            elseif functional and not host[name] then
                if name~="HashSumGenerator" then
                    assert(name==steps[1],"Unclassified generator step: "..name)
                    table.remove(steps,1)
                end
            elseif name~="DraftMethods" or not O.env("BRANCH"):match("^alpaca/%d+$") then
                add(name,"process","shared","  needs: ["..previous.."]\n  variables: { OPI_PROCESS_STEP: "..name.." }")
                previous = name
            end
        end
        assert(not functional or not next(services),"Missing CLI service step")
        assert(#steps==0,"Generator steps do not match MainProcessingScript")
        assert(seen.Dependencies and seen.TestCatalog and seen.SbslGenerator and seen.HashSumGenerator)
        add("Commit","commit","shared",[[  dependencies: []
  artifacts:
    paths: [generated.env]
    reports: { dotenv: generated.env }
    expire_in: 1 day]])
        if mode=="generate" then O.write("pipeline.yml",table.concat(yaml,"\n").."\n");return end
        if O.env("CANDIDATE_LINUX")=="true" then
            local suite,lib=O.env("TEST_SUITE"),O.env("TEST_LIBRARY")
            assert(functional and pinnedLibrary() and O.env("ADDINS_BRANCH")=="addins" and O.env("RELEASE_JOB")=="0")
            linuxJobs(suite.."_linux",lib,lib=="Core" and {"Core"} or {"Core",lib},false,true,true)
        end
        if parallel then
            local lib=O.env("TEST_LIBRARY")
            testJobs(lib=="Core" and {"Core"} or {"Core",lib},"os_ru_")
        end
        add("OpiCliCheck","verify","job",functional and [[  image: opi-runtime:local
  tags: [opi-linux]
  environment: null
  before_script: []
  after_script: []
  needs: [{ job: GenerateLinux, artifacts: true }, { job: Commit, artifacts: true }]
  variables:
    GIT_STRATEGY: clone
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
  script: [python3 -B ci/lua/generate.py check-cli]
]] or "  dependencies: [Commit]")
        if not functional and O.env("SKIP_DB_UPDATE")~="true" then add("OpiBaseUpdate","verify","job") end
    end
    if not functional and (mode=="package" or mode=="docs" or not (O.env("ALPACA_LIGHT")=="true" and O.env("BRANCH"):match("^alpaca/%d+$"))) then
        if mode=="package" or (mode=="build" and O.env("UPLOAD_ARTIFACTS")=="true") then
            add("ReleaseInputs","verify","job",[[  tags: [opi-linux]
  image: opi-runtime:local
  environment: null
  before_script: []
  parallel: 4
  dependencies: []
  timeout: 4h
  variables:
    GIT_CONFIG_GLOBAL: /dev/null
    GIT_STRATEGY: clone
  script: [python3 -B ci/lua/release_inputs.py build]
  artifacts:
    paths: [release-inputs/]
    expire_in: 1 day
]])
            for _,lang in ipairs({"ru","en"}) do
                add("ReleasePlatform_"..lang,"release_export","job",[[  tags: [opi-linux]
  image: opi-runtime:local
  environment: null
  before_script: []
  variables:
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
  script:
    - python3 -B ci/lua/release_inputs.py onec ]]..lang.."\n"..[[
  artifacts:
    paths: [release-onec/]
    expire_in: 1 day
]])
            end
        end
        if mode~="docs" then
            local options=""
            if mode=="package" and O.env("UPLOAD_ARTIFACTS")~="true" then
                assert(O.env("BRANCH")=="main" and O.env("ADDINS_BRANCH")=="addins")
                options=[[  tags: [opi-linux]
  image: opi-runtime:local
  environment: null
  before_script: []
  variables:
    GIT_CONFIG_GLOBAL: /tmp/opi.gitconfig
    GIT_STRATEGY: clone
  script:
    - git fetch --depth=1 --no-tags origin +refs/heads/addins:refs/remotes/origin/addins
    - python3 -B ci/lua/release_inputs.py collect
    - python3 -B ci/lua/release_guard.py packed
]]
            end
            add("OpiRelease","package","job",options..[[  artifacts:
    expire_in: 7 days
    paths: [big-floppa-out/]
]]) end
        siteJobs(false)
    end
else error("Unknown mode") end
if mode=="publish" or mode=="stable" then
    add("UpdateStable",mode=="publish" and "save" or "verify","job",[[  dependencies: []
  variables: { GIT_CLONE_PATH: "$CI_BUILDS_DIR/opi-stable", GIT_STRATEGY: fetch, GIT_DEPTH: "0" }
  script: [lua ci/lua/stable.lua]
]])
end
local graph=table.concat(yaml,"\n").."\n"
if functional then
    -- Use the same issue-specific paths in Runner, PowerShell and the runtime owner checks.
    local suffix="-i"..assert(O.env("BRANCH"):match("^alpaca/(%d+)$"))
    -- Match BigFloppa.rules. The branch and stand leases may overlap even
    -- for one issue. Reuse a workspace only within a single resource group.
    local branchLease=O.env("CANDIDATE_COMPONENTS")=="" and
        (O.env("TEST_SUITE")=="1c" or (O.env("TEST_SUITE")=="os" and O.env("TEST_LIBRARY")=="Core"))
    if not branchLease then suffix=suffix.."-s" end
    graph=graph:gsub("opi%-main","opi-main"..suffix)
        :gsub("CI_BUILDS_DIR/opi%-tests","CI_BUILDS_DIR/opi-tests"..suffix)
        :gsub("'opi%-tests'","'opi-tests"..suffix.."'")
end
O.write("pipeline.yml",graph)
