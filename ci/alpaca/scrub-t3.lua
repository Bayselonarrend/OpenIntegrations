-- The job is over: the Jenkins MCP server of this workspace leaves T3 Code, so its
-- token does not stay in the settings. prepare-mcp.lua saves the server again at the
-- next start of the job. The Cline MCP file of the session goes too: it carried the
-- token of this job.
local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local T = dofile(dir .. "/lib/t3.lua")(A)

if A.env("ALPACA_AGENT") == "" then os.exit(0) end
local agent = A.agent(A.env("ALPACA_AGENT"))
local declaredPath = A.root .. "/agents/" .. agent.id .. "/mcp.json"
local project = A.trim(A.read(A.out .. "/t3-project.txt") or "")
local ok, err = pcall(function()
    if project == "" or not A.isfile(declaredPath) then return end
    local declared = A.decode(A.read(declaredPath), "mcp.json")
    local remove = {}
    for name, server in pairs(type(declared.mcpServers) == "table" and declared.mcpServers or {}) do
        if type(server) == "table" and type(server.url) == "string" then remove[name] = false end
    end
    if next(remove) then T.override(project, remove) end
end)
if not ok then print("T3 Code MCP cleanup failed: " .. tostring(err)) end
-- The Cline file holds the token of this job and outlives the session on disk.
local clineFile = A.out .. "/cline-mcp.json"
if A.isfile(clineFile) then
    local removed, reason = os.remove(clineFile)
    if not removed then A.die("Cannot remove Cline MCP settings: " .. tostring(reason)) end
    T.clear_cline_mcp(A.abspath(clineFile))
end
os.remove(A.out .. "/jenkins-mcp.scrub")
os.exit(0)
