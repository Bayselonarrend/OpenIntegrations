-- The trigger owns the stand for the entire child pipeline, including gaps between jobs.
local O = dofile("ci/lib/os.lua")
local mode = O.env("OPI_MODE")
local yaml = {[[stages: [prepare, process, commit, verify, package, docs]
default:
  tags: [opi-windows]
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
if mode=="check" then
    add("Check","prepare","job")
elseif mode=="agents" or mode=="agent-check" then
    dofile("ci/lua/agent-plan.lua")(O,add,mode=="agent-check")
elseif mode=="sonar" then
    add("Sonar","verify","job")
elseif mode=="publish" then
    assert(O.env("BRANCH")=="main" and tonumber(O.env("RELEASE_JOB"))>0,"Specify release_job on main")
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
    for _,lib in ipairs(libs) do
        add(suite.."_"..O.env("TEST_LANGUAGE").."_"..lib,lib=="Core" and "prepare" or "verify","job",
            "  resource_group: opi-test-data\n  variables: { OPI_LIBRARY: "..lib.." }\n"..[[
  timeout: 6h
  artifacts:
    when: always
    reports: { junit: test-results.xml }
    expire_in: 7 days]])
    end
elseif mode=="build" or mode=="package" then
    if mode=="build" then
        if O.env("REBUILD_ADDINS")=="true" then add("RebuildAddins",".pre","job") end
        add("Prepare","prepare","shared",'  variables: { GIT_CHECKOUT: "true" }')
        local previous = "Prepare"
        local seen = {}
        for name in O.read("ci/os/MainProcessingScript.os"):gmatch('Или Шаг = "([%w_]+)"') do
            assert(not seen[name], name)
            seen[name] = true
            add(name,"process","shared","  needs: ["..previous.."]\n  variables: { OPI_PROCESS_STEP: "..name.." }")
            previous = name
        end
        assert(seen.Dependencies and seen.JenkinsTestsMethods and seen.SbslGenerator)
        add("Commit","commit","shared",[[  artifacts:
    reports: { dotenv: generated.env }
    expire_in: 1 day]])
        add("OpiCliCheck","verify","job")
        if O.env("SKIP_DB_UPDATE")~="true" then add("OpiBaseUpdate","verify","job") end
    end
    if mode=="package" or not (O.env("ALPACA_LIGHT")=="true" and O.env("BRANCH"):match("^alpaca/%d+$")) then
        add("OpiRelease","package","job",[[  artifacts:
    expire_in: 7 days
    paths: [big-floppa-out/]
]])
        for _,lang in ipairs({"ru","en"}) do
            add("Docs_"..lang,"docs","job", "  dependencies: "..(mode=="build" and "[Commit]" or "[]"))
        end
    end
else error("Unknown mode") end
O.write("pipeline.yml",table.concat(yaml,"\n").."\n")
