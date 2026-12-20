-- Only promote a published tag already reachable from protected GitLab main.
local O=dofile("ci/lib/os.lua")
local env=O.env
local mode=env("OPI_MODE")
assert(env("CI_COMMIT_BRANCH")=="main" and env("CI_COMMIT_REF_PROTECTED")=="true"
    and env("CI_PIPELINE_SOURCE")=="parent_pipeline" and env("CI_JOB_NAME")=="UpdateStable")
assert(mode=="publish" or mode=="stable")
local function capture(...)
    local text,status=O.capture({...})
    assert(status==0,"Failed to resolve release metadata or revision")
    return O.trim(text)
end
local function revision(ref)
    local sha=capture("git","rev-parse","--verify",ref)
    assert(#sha==40 and sha:match("^%x+$"))
    return sha
end
local tag=assert(capture("oscript","ci/os/LatestRelease.os"):match("stable%-version=(v?%d+%.%d+%.%d+)$"),
    "Cannot identify latest stable version")
if mode=="publish" then
    local version=dofile("ci/alpaca/lib/json.lua").decode(O.read("ci/config.json")).primary.value.version.value
    assert(tag==version,"Published version is not the latest release")
end
local ref="refs/tags/"..tag
local output=capture("git","ls-remote","--exit-code","--tags",
    "https://github.com/Bayselonarrend/OpenIntegrations.git",ref.."*")
local tags={}
for sha,name in output:gmatch("(%x+)%s+(refs/tags/%S+)") do tags[name]=sha end
local target=assert(tags[ref.."^{}"] or tags[ref],"Missing published tag")
assert(#target==40 and target:match("^%x+$"))
local head=revision("HEAD")
assert(head==env("CI_COMMIT_SHA") and (mode~="publish" or target==head),"Release SHA mismatch")
-- Parent variables can override job-level GIT_DEPTH on a reused Runner checkout.
local function ancestor(old,new)
    if old==new then return true end
    if capture("git","rev-parse","--is-shallow-repository")=="true" then
        assert(O.run({"git","fetch","--no-tags","--unshallow","origin","refs/heads/main"})==0,
            "Cannot fetch main history")
    end
    return O.run({"git","merge-base","--is-ancestor",old,new})==0
end
assert(ancestor(target,head),"Release is outside main")
local stable="refs/heads/stable"
local current=capture("git","ls-remote","--exit-code","origin",stable):match("^(%x+)%s")
assert(current and #current==40,"Missing stable branch")
if current~=target then
    assert(ancestor(current,target),"Refusing to rewind stable")
    assert(O.run({"git","push","origin",target..":"..stable})==0,"Stable push rejected")
end
print("stable "..tag.." "..target)
