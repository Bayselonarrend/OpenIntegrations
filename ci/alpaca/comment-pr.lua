local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local G = dofile(A.lib .. "/gitlab.lua")(A)

local bodyFile = arg[1]
local target = arg[2] or "pr"
if target ~= "pr" and target ~= "issue" then A.die("Bad comment target: " .. tostring(target)) end
if not bodyFile or not A.isfile(bodyFile) then A.die("Comment file not found: " .. tostring(bodyFile)) end

local id = target=="issue" and A.issue() or A.trim(A.read(A.out.."/pr.txt") or "")
local text = A.read(bodyFile)
local redacted
text, redacted = A.redact(text)
if redacted > 0 then print("Removed Jenkins MCP token from the GitLab comment") end
if not text:find("<!-- alpaca -->", 1, true) then
    text = "<!-- alpaca -->\r\n\r\n" .. text
end
text = A.stamp_job(text)
text = A.brief(text)
if #text > 60000 then text = A.clip(text, 60000) .. "\r\n..." end
G.comment(target=="pr",id,text)
