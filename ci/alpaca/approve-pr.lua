local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")
local stand=dofile(A.lib.."/stand.lua")(A)
local reviewing=stand.reviewing()
local G=reviewing and stand.client() or dofile(A.lib.."/gitlab.lua")(A)

local verdict = A.read(A.out .. "/verdict.txt")
if not verdict then A.die("verdict.txt is missing") end
local line = nil
for _, row in ipairs(A.lines(verdict)) do
    if A.trim(row) ~= "" then
        line = row
        break
    end
end
local verdictWord = A.trim(line or ""):lower()
if verdictWord ~= "approve" and verdictWord ~= "accept" then os.exit(2) end

local pr = reviewing and (stand.id() or "") or A.trim(A.read(A.out .. "/pr.txt") or "")
if not pr:match("^%d+$") then A.die("Bad PR number: " .. pr) end
local text = A.read(A.out .. "/comment.md")
if not text then A.die("comment.md is missing") end
text = A.trim(text)
local redacted
text, redacted = A.redact(text)
if redacted > 0 then print("Removed MCP token from the GitLab review") end
if not text:find("<!-- alpaca -->", 1, true) then
    text = "<!-- alpaca -->\r\n\r\n" .. text
end
text = A.stamp_job(text)
text = A.brief(text)
if #text > 60000 then text = A.clip(text, 60000) end
local head, code
if reviewing then
    head, code = stand.head(), 0
else
    head, code = A.capture({ "git", "rev-parse", "HEAD" })
    head = A.trim(head)
end
if code ~= 0 or #head ~= 40 then A.die("Missing review revision") end
local current=G.view(true,pr)
if current.headRefOid~=head or current.headRefName~=A.branch() then A.die("MR changed after review") end
local path=G.path(true,pr)
local approved=false
for _,item in ipairs(G.api(path.."/approvals").approved_by or {}) do
    if A.ieq(item.user.username,A.agent(A.env("ALPACA_AGENT")).login) then approved=true end
end
if not approved then G.api(path.."/approve","POST",{sha=head}) end
G.comment(true,pr,text.."\n\n<!-- alpaca-approval: "..head.." -->")
