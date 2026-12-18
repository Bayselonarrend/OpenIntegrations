-- Fail closed on common node provisioning mistakes. The VM is the isolation boundary.
local A = dofile("ci/alpaca/lib/alpaca.lua")
assert(A.env("NODE_NAME") ~= "" and not A.jenkins_home(), "Jenkins controller files visible on Alpaca worker")
local root = A.env("WORKSPACE"):gsub("\\","/")
local parent = root:match("^(.*)/Alpaca/")
assert(parent and not root:lower():find("/.jenkins/",1,true), "Controller workspace not allowed")
for _, path in ipairs({"OPITest", "OpiBuild", "BigFloppa"}) do
    assert(not A.isdir(parent .. "/" .. path), "Shared Jenkins workspace not allowed")
end
