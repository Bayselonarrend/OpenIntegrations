-- Never accept a task body from Jenkins, an issue description or the model.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local T = dofile(A.lib .. "/targets.lua")(A)
local M = dofile(A.lib .. "/maintenance.lua")(A)
local agent = A.agent("nikita")
local issue, id = A.issue(), A.env("COMMENT")
assert(A.env("JOB_NAME") == "Alpaca/Nikita/AlpacaAdmin" and id:match("^[%w_%-]+$"), "Wrong job or comment")
local state, code = A.capture({"gh","issue","view",issue,"--repo",A.repo,"--json","state","--jq",".state"})
assert(code == 0 and A.trim(state) == "OPEN", "Expected an open issue")
local stamps = T.stamps(tonumber(issue), 0)
local directive = A.latest_directive(stamps, agent)
assert(directive and directive.id == id and A.wakes(agent, directive, A.latest_start(agent, stamps), directive),
    "Stale or already handled request")
local task = assert(M.task(directive, os.time()), "Expected a new, unedited owner comment")
local home = dofile(A.lib .. "/t3.lua")(A).home()
local claims = home .. "/alpaca/admin-claims"
A.mkdirs(claims)
-- A persistent, exclusive directory per command. Removing the reaction cannot replay it.
assert(A.exec("mkdir " .. A.quote(claims .. "/" .. id)) == 0, "Request already claimed or claim storage unavailable")
T.eyes(id)
A.write(A.out .. "/mode.txt", "maintenance")
A.write(A.out .. "/task.md", assert(A.read(A.root .. "/prompts/maintenance.md")) .. "\n\n" .. task)
