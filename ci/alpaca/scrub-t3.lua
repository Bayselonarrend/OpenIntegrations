local A = dofile("ci/alpaca/lib/alpaca.lua")
local T = dofile(A.lib .. "/t3.lua")(A)
os.remove(A.out .. "/session.env")
T.restore_environment()
local project = A.trim(A.read(A.out .. "/t3-project.txt") or "")
if project ~= "" then
    -- Leave all global integrations disabled between agent sessions.
    local disabled = {}
    for _, name in ipairs(T.project_servers(project)) do disabled[name] = { enabled = false } end
    if next(disabled) then T.override(project, disabled) end
end
